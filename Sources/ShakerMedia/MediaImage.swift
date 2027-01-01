import Foundation

public enum ImageEffect: Equatable, Sendable {
    case brightness(Double), contrast(Double), saturation(Double)
    case invert, mirror, rotateRight
    /// Integer pixels measured from the top left of the image at this
    /// point in the effect chain. The rectangle must fit without clipping.
    case crop(x: Int, y: Int, width: Int, height: Int)

    func check() throws {
        switch self {
        case .brightness(let value): guard (-1...1).contains(value) else { throw MediaFailure.invalidEffect }
        case .contrast(let value): guard (0...3).contains(value) else { throw MediaFailure.invalidEffect }
        case .saturation(let value): guard (0...2).contains(value) else { throw MediaFailure.invalidEffect }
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
            try RGBImage.check(width, height)
            guard base64.utf8.count == width * height * 4, let data = Data(base64Encoded: base64)
            else { throw MediaFailure.invalidImage }
            image = try RGBImage(width: width, height: height, pixels: Array(data))
        }
        for effect in effects { try image.apply(effect) }
        return image
    }
}

/// Top-to-bottom, packed RGB pixels with byte channels in the range 0...255.
public struct RGBImage: Sendable, Equatable {
    public private(set) var width: Int
    public private(set) var height: Int
    public private(set) var pixels: [UInt8]

    fileprivate static let dimensionLimit = 4096
    fileprivate static let pixelLimit = 786_432

    fileprivate static func check(_ width: Int, _ height: Int) throws {
        guard (1...dimensionLimit).contains(width), (1...dimensionLimit).contains(height),
              width * height <= pixelLimit else { throw MediaFailure.limit }
    }

    public init(width: Int, height: Int, pixels: [UInt8]) throws {
        try Self.check(width, height)
        guard pixels.count == width * height * 3 else { throw MediaFailure.invalidImage }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(bmp data: Data) throws {
        guard (54...MediaDocument.resourceByteLimit).contains(data.count) else { throw MediaFailure.invalidImage }
        let b = Array(data)
        let start = b.u32(10), width = b.u32(18), height = b.u32(22)
        guard b.starts(with: "BM".utf8), b.u32(2) == b.count, b.u32(14) == 40,
              b.u16(26) == 1, b.u16(28) == 24, b.u32(30) == 0, start >= 54, start <= b.count
        else { throw MediaFailure.invalidImage }
        try Self.check(width, height)
        let row = (width * 3 + 3) & ~3
        guard start + row * height <= b.count else { throw MediaFailure.invalidImage }
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 3)
        for y in (0..<height).reversed() {
            for x in 0..<width {
                let p = start + row * y + 3 * x
                pixels += [b[p + 2], b[p + 1], b[p]]
            }
        }
        try self.init(width: width, height: height, pixels: pixels)
    }

    public func bmp() -> Data {
        let row = (width * 3 + 3) & ~3
        var b = Array("BM".utf8)
        b.reserveCapacity(54 + row * height)
        for n in [54 + row * height, 0, 54, 40, width, height] { b.put32(n) }
        b.put16(1)
        b.put16(24)
        for n in [0, row * height, 0, 0, 0, 0] { b.put32(n) }
        for y in (0..<height).reversed() {
            for x in 0..<width {
                let p = (y * width + x) * 3
                b += [pixels[p + 2], pixels[p + 1], pixels[p]]
            }
            b += repeatElement(0, count: row - width * 3)
        }
        return Data(b)
    }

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
        }
    }
}
