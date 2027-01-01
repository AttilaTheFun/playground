import Foundation

public enum ImageEffect: Equatable, Sendable {
    case brightness(Double), contrast(Double), saturation(Double)
    case invert, mirror, rotateRight
    case trace(TraceSettings)
    /// Integer pixels measured from the top left of the image at this
    /// point in the effect chain. The rectangle must fit without clipping.
    case crop(x: Int, y: Int, width: Int, height: Int)

    func check() throws {
        switch self {
        case .brightness(let value): guard (-1...1).contains(value) else { throw MediaFailure.invalidEffect }
        case .contrast(let value): guard (0...3).contains(value) else { throw MediaFailure.invalidEffect }
        case .saturation(let value): guard (0...2).contains(value) else { throw MediaFailure.invalidEffect }
        case .trace(let settings): try settings.check()
        case let .crop(x, y, width, height):
            // A resource may not yet be open. Reject rectangles that cannot
            // fit any supported input, before adding untrusted coordinates.
            guard x >= 0, y >= 0, width > 0, height > 0,
                  x <= RGBImage.dimensionLimit - width, y <= RGBImage.dimensionLimit - height,
                  (x + width) * (y + height) <= RGBImage.pixelLimit else { throw MediaFailure.invalidEffect }
        default: break
        }
    }
}

public enum ImageInput: MediaInput {
    public typealias Effect = ImageEffect
    public typealias Output = RGBImage
    case gradient(width: Int, height: Int, first: UInt32, last: UInt32)
    case rgb(width: Int, height: Int, base64: String)
    case vector(VectorImage)

    case resource(String)

    public var resourcePath: String? { if case .resource(let path) = self { path } else { nil } }

    public func validateReference(_ effects: [ImageEffect]) throws {
        guard let path = resourcePath else { throw MediaFailure.invalidResource }
        try MediaDocument.validatePath(path, suffix: ".bmp")
        guard effects.count <= 24 else { throw MediaFailure.limit }
        for effect in effects { try effect.check() }
    }

    public static func decodingResource(_ bytes: Data) throws -> Self {
        .storing(try RGBImage(bmp: bytes))
    }

    public static let initial = Self.gradient(width: 320, height: 200, first: 0x1E285B, last: 0xFFC260)
    public var embedded: Bool { if case .rgb = self { true } else { false } }
    public var isSnapshot: Bool { if case .vector = self { true } else { embedded } }

    public static func containsAnalysis(_ effects: [ImageEffect]) -> Bool {
        effects.contains { if case .trace = $0 { true } else { false } }
    }

    public func keepsModel(after effects: [ImageEffect]) -> Bool {
        if case .trace = effects.last { return true }
        if case .vector = self { return effects.isEmpty }
        return false
    }

    public func materializing(_ effects: [ImageEffect]) throws -> ImageInput {
        guard effects.count <= 24 else { throw MediaFailure.limit }
        if case let .trace(settings) = effects.last {
            let input = try render(Array(effects.dropLast()))
            return .vector(try settings.trace(input))
        }
        if case .vector(let vector) = self, effects.isEmpty {
            try vector.validate()
            return self
        }
        return .storing(try render(effects))
    }

    /// Source navigation checks the literal and dimensions without running
    /// potentially expensive image processing on the main actor.
    public func validateRecipe(_ effects: [ImageEffect]) throws {
        guard effects.count <= 24 else { throw MediaFailure.limit }
        var width: Int, height: Int
        switch self {
        case .resource: throw MediaFailure.missingResource
        case .gradient(let w, let h, let first, let last):
            try RGBImage.check(w, h)
            guard first <= 0xFFFFFF, last <= 0xFFFFFF else { throw MediaFailure.invalidImage }
            (width, height) = (w, h)
        case .rgb(let w, let h, let base64):
            _ = try Self.decode(base64, width: w, height: h)
            (width, height) = (w, h)
        case .vector(let vector):
            try vector.validate()
            (width, height) = (vector.width, vector.height)
        }
        for effect in effects {
            try effect.check()
            switch effect {
            case .crop(let x, let y, let w, let h):
                guard x <= width - w, y <= height - h else { throw MediaFailure.invalidEffect }
                (width, height) = (w, h)
            case .rotateRight: swap(&width, &height)
            default: break
            }
        }
    }

    private static func decode(_ base64: String, width: Int, height: Int) throws -> Data {
        try RGBImage.check(width, height)
        guard base64.utf8.count == width * height * 4, let data = Data(base64Encoded: base64),
              data.count == width * height * 3 else { throw MediaFailure.invalidImage }
        return data
    }

    public static func storing(_ output: RGBImage) -> Self {
        .rgb(width: output.width, height: output.height, base64: Data(output.pixels).base64EncodedString())
    }

    public func render(_ effects: [ImageEffect]) throws -> RGBImage {
        guard effects.count <= 24 else { throw MediaFailure.limit }
        var image: RGBImage
        switch self {
        case .resource: throw MediaFailure.missingResource
        case let .gradient(width, height, first, last):
            try RGBImage.check(width, height)
            guard first <= 0xFFFFFF, last <= 0xFFFFFF else { throw MediaFailure.invalidImage }
            var pixels = [UInt8]()
            pixels.reserveCapacity(width * height * 3)
            let span = max(1, width + height - 2)
            for y in 0..<height {
                for x in 0..<width {
                    for shift in [16, 8, 0] {
                        let a = Int((first >> shift) & 255)
                        let b = Int((last >> shift) & 255)
                        pixels.append(UInt8((a * (span - x - y) + b * (x + y)) / span))
                    }
                }
            }
            image = try RGBImage(width: width, height: height, pixels: pixels)
        case let .rgb(width, height, base64):
            let data = try Self.decode(base64, width: width, height: height)
            image = try RGBImage(width: width, height: height, pixels: Array(data))
        case .vector(let vector):
            image = try vector.render()
        }
        for effect in effects { try image.apply(effect) }
        return image
    }
}

public extension MediaRecipe where Input == ImageInput {
    /// Insert a live trace or replace the trace at a known position.
    /// Later effects continue to consume its rasterized result.
    func tracing(_ settings: TraceSettings, at index: Int) throws -> Self {
        var next = effects
        guard (0...next.count).contains(index) else { throw MediaFailure.invalidEffect }
        if next.indices.contains(index), case .trace = next[index] {
            next[index] = .trace(settings)
        } else {
            next.insert(.trace(settings), at: index)
        }
        return try replacing(effects: next)
    }

    /// Retrieve the scalable result if the last stage still represents paths.
    /// Subsequent pixel effects intentionally produce a raster result.
    func vectorImage() throws -> VectorImage? {
        if let frozen {
            guard case .vector(let vector) = frozen else { return nil }
            try vector.validate()
            return vector
        }
        guard source.keepsModel(after: effects) else { return nil }
        let model = try selfContained()
        guard case .vector(let drawing) = try model.source.materializing(effects) else { return nil }
        return drawing
    }
}

extension RGBImage {
    fileprivate mutating func apply(_ effect: ImageEffect) throws {
        func byte(_ value: Double) -> UInt8 { UInt8(clamping: Int(value.rounded())) }
        try effect.check()
        switch effect {
        case let .crop(x, y, w, h):
            guard x <= width - w, y <= height - h else { throw MediaFailure.invalidEffect }
            var output = [UInt8]()
            output.reserveCapacity(w * h * 3)
            for row in y..<(y + h) {
                let start = (row * width + x) * 3
                output.append(contentsOf: pixels[start..<(start + w * 3)])
            }
            width = w
            height = h
            pixels = output
        case .mirror, .rotateRight:
            var output = pixels
            for y in 0..<height {
                for x in 0..<width {
                    let p = (y * width + x) * 3
                    let q = (effect == .mirror ? y * width + width - 1 - x : x * height + height - 1 - y) * 3
                    for c in 0..<3 { output[q + c] = pixels[p + c] }
                }
            }
            if effect == .rotateRight { (width, height) = (height, width) }
            pixels = output
        case .saturation(let factor):
            for p in stride(from: 0, to: pixels.count, by: 3) {
                let luma = 0.2126 * Double(pixels[p]) + 0.7152 * Double(pixels[p + 1]) + 0.0722 * Double(pixels[p + 2])
                for i in p...p + 2 { pixels[i] = byte(luma + factor * (Double(pixels[i]) - luma)) }
            }
        case .brightness(let offset):
            pixels = pixels.map { byte(Double($0) + 255 * offset) }
        case .contrast(let factor):
            pixels = pixels.map { byte(127.5 + factor * (Double($0) - 127.5)) }
        case .invert:
            pixels = pixels.map { 255 - $0 }
        case .trace(let settings):
            self = try settings.trace(self).render()
        }
    }
}
