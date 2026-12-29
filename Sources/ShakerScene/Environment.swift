import Foundation
import ShakerGeometry

/// Latitude-longitude lighting in linear RGB. The middle of the panorama
/// faces +Z and its right quarter faces +X. Positive yaw turns +Z toward +X.
/// Pixels live in the scene so a project never needs an external file.
public struct EnvironmentMap: Sendable, Equatable, Codable {
    public static let width = 256
    public static let height = 128
    public var yaw: Float
    public var intensity: Float
    public let rgbe: Data

    public var isValid: Bool {
        yaw.isFinite && intensity.isFinite && (0...10000).contains(intensity)
            && rgbe.count == Self.width * Self.height * 4
    }

    /// Build a panorama from a directional radiance function.
    public init(yaw: Float = 0, intensity: Float = 1, radiance: (Vector3) -> Vector3) throws {
        var bytes = Data()
        bytes.reserveCapacity(Self.width * Self.height * 4)
        for y in 0..<Self.height {
            let theta = (Float(y) + 0.5) * .pi / Float(Self.height)
            for x in 0..<Self.width {
                let phi = (Float(x) + 0.5) * (2 * .pi) / Float(Self.width) - .pi
                let color = radiance([sin(theta) * sin(phi), cos(theta), sin(theta) * cos(phi)])
                try Self.encode(color, into: &bytes)
            }
        }
        rgbe = bytes
        self.intensity = intensity
        self.yaw = yaw
        guard isValid else { throw SceneError.invalidDocument }
    }

    private static func encode(_ c: Vector3, into bytes: inout Data) throws {
        guard c.finite, min(c.x, c.y, c.z) >= 0 else { throw SceneError.invalidDocument }
        let peak = max(c.x, c.y, c.z)
        if peak < 1e-20 {
            bytes.append(contentsOf: [0, 0, 0, 0])
            return
        }
        let exponent = min(peak.exponent + 1, 32)
        let factor = Float(sign: .plus, exponent: 8 - exponent, significand: 1)
        for i in 0..<3 { bytes.append(UInt8(min(255, c[i] * factor))) }
        bytes.append(UInt8(exponent + 128))
    }

    public static func decode(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ e: UInt8) -> Vector3 {
        guard e > 0 else { return .zero }
        let scale = Float(sign: .plus, exponent: min(Int(e), 160) - 136, significand: 1)
        return Vector3(Float(r), Float(g), Float(b)) * scale
    }

    /// A neutral cyclorama with a warm overhead softbox and a narrow blue rim.
    public static func softboxes(yaw: Float = 0, intensity: Float = 1) throws -> Self {
        let key = Vector3(-0.65, 0.65, 0.4).normalized()
        let across = cross(key, [0, 1, 0]).normalized()
        let up = cross(across, key)
        return try Self(yaw: yaw, intensity: intensity) { d in
            let face = dot(key, d)
            if face > 0 && abs(dot(across, d)) < face * 0.47 && abs(dot(up, d)) < face * 0.28 {
                return [9, 7.5, 6.1]
            }
            if d.x > 0.5 && abs(d.z + 0.38) < 0.085 && abs(d.y - 0.12) < 0.6 {
                return [2.8, 4.8, 8]
            }
            return Vector3(0.25, 0.28, 0.34) * (1 + d.y * 0.7)
        }
    }
}

extension EnvironmentMap {
    /// Read a Radiance RGBE panorama, accepting the common -Y +X layout,
    /// modern channel RLE, legacy pixel RLE and literal scanlines. Accumulate one row at a time.
    public init(hdr data: Data, yaw: Float = 0, intensity: Float = 1) throws {
        guard data.count <= 64 * 1024 * 1024 else { throw SceneError.budgetExceeded }
        var cursor = data.startIndex
        let invalid = SceneError.invalidDocument
        func byte() throws -> UInt8 {
            guard cursor < data.endIndex else { throw invalid }
            defer { cursor += 1 }
            return data[cursor]
        }
        func line() throws -> String {
            let start = cursor
            while try byte() != 10 {
                guard cursor - start < 1024 else { throw invalid }
            }
            var end = cursor - 1
            if end > start && data[end - 1] == 13 { end -= 1 }
            return String(decoding: data[start..<end], as: UTF8.self)
        }
        let magic = try line()
        guard magic == "#?RADIANCE" || magic == "#?RGBE" else { throw invalid }
        var format = false
        while true {
            guard cursor - data.startIndex < 16384 else { throw invalid }
            let field = try line()
            if field.isEmpty { break }
            if field == "FORMAT=32-bit_rle_rgbe" { format = true }
        }
        let layout = try line().split(separator: " ")
        guard format, layout.count == 4, layout[0] == "-Y", layout[2] == "+X",
            let width = Int(layout[3]), let height = Int(layout[1]),
            (1...4096).contains(height), width == 2 * height
        else { throw invalid }
        var row = Array(repeating: UInt8.zero, count: width * 4)
        var sums = Array(repeating: Vector3.zero, count: Self.width * Self.height)
        var weights = Array(repeating: Float.zero, count: sums.count)
        for y in 0..<height {
            guard data.endIndex - cursor >= 4 else { throw invalid }
            if width >= 8, data[cursor] == 2, data[cursor + 1] == 2, data[cursor + 2] < 128 {
                cursor += 2
                let length = try Int(byte()) * 256 + Int(byte())
                guard length == width else { throw invalid }
                for channel in 0..<4 {
                    var x = 0
                    while x < width {
                        let code = Int(try byte())
                        let count = code > 128 ? code - 128 : code
                        guard count > 0, count <= width - x else { throw invalid }
                        let value = code > 128 ? try byte() : 0
                        for pixel in x..<(x + count) { row[pixel * 4 + channel] = code > 128 ? value : try byte() }
                        x += count
                    }
                }
            } else {
                // A legacy run repeats the preceding pixel. Adjacent markers
                // give successive low-to-high bytes of the repeat count.
                var x = 0
                var shift = 0
                while x < width {
                    let start = 4 * x
                    for i in start..<(start + 4) { row[i] = try byte() }
                    if row[start] == 1 && row[start + 1] == 1 && row[start + 2] == 1 {
                        guard x > 0, shift < 16 else { throw invalid }
                        let count = Int(row[start + 3]) << shift
                        guard count <= width - x, count > 0 || shift == 0 else { throw invalid }
                        for i in start..<(start + 4 * count) { row[i] = row[i - 4] }
                        shift += 8
                        x += count
                    } else {
                        shift = 0
                        x += 1
                    }
                }
            }
            // Area overlap keeps small bright emitters even at nonintegral scales.
            let y0 = y * Self.height
            let y1 = y0 + Self.height
            for x in 0..<width {
                let j = 4 * x
                let c = Self.decode(row[j], row[j + 1], row[j + 2], row[j + 3])
                let x0 = x * Self.width
                let x1 = x0 + Self.width
                for v in (y0 / height)...((y1 - 1) / height) {
                    let dy = min(y1, (v + 1) * height) - max(y0, v * height)
                    for u in (x0 / width)...((x1 - 1) / width) {
                        let dx = min(x1, (u + 1) * width) - max(x0, u * width)
                        let weight = Float(dx * dy)
                        sums[v * Self.width + u] += c * weight
                        weights[v * Self.width + u] += weight
                    }
                }
            }
        }
        var bytes = Data()
        bytes.reserveCapacity(sums.count * 4)
        for i in sums.indices { try Self.encode(sums[i] / weights[i], into: &bytes) }
        rgbe = bytes
        self.yaw = yaw
        self.intensity = intensity
        guard isValid else { throw invalid }
    }
}
