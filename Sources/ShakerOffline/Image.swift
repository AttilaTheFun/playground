import Foundation

public struct Image: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let rgb: [UInt8]

    public init(width: Int, height: Int, rgb: [UInt8]) {
        precondition(width > 0 && height > 0 && rgb.count == width * height * 3)
        self.width = width
        self.height = height
        self.rgb = rgb
    }

    /// An 8-bit RGB PNG with uncompressed DEFLATE blocks. Available on
    /// headless machines without platform image frameworks or helper tools.
    public func png() -> Data {
        func bytes(_ n: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
        var output = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let table = (0..<256).map { value -> UInt32 in
            var r = UInt32(value)
            for _ in 0..<8 { r = (r >> 1) ^ (r & 1 == 0 ? 0 : 0xedb8_8320) }
            return r
        }
        func chunk(_ name: String, _ payload: [UInt8]) {
            output.append(contentsOf: bytes(UInt32(payload.count)))
            var crc = UInt32.max
            for part in [Array(name.utf8), payload] {
                for b in part {
                    crc = table[Int((crc ^ UInt32(b)) & 255)] ^ (crc >> 8)
                }
                output.append(contentsOf: part)
            }
            output.append(contentsOf: bytes(~crc))
        }
        let header = bytes(UInt32(width)) + bytes(UInt32(height)) + [8, 2, 0, 0, 0]
        chunk("IHDR", header)
        chunk("sRGB", [0])
        var z: [UInt8] = [0x78, 0x01]
        var a: UInt32 = 1
        var b: UInt32 = 0
        let stride = width * 3 + 1
        let total = stride * height
        var offset = 0
        while offset < total {
            let count = min(65535, total - offset)
            z.append(offset + count == total ? 1 : 0)
            let size = UInt16(count)
            for v in [size, ~size] {
                z.append(UInt8(truncatingIfNeeded: v))
                z.append(UInt8(v >> 8))
            }
            for i in offset..<(offset + count) {
                let value: UInt8 = i % stride == 0 ? 0 : rgb[i - (i / stride) - 1]
                a = (a + UInt32(value)) % 65521
                b = (b + a) % 65521
                z.append(value)
            }
            offset += count
        }
        z += bytes(b << 16 | a)
        chunk("IDAT", z)
        chunk("IEND", [])
        return output
    }
}
