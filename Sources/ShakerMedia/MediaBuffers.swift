import Foundation

/// Top-to-bottom, packed RGB pixels with byte channels in the range 0...255.
public struct RGBImage: Sendable, Equatable {
    public internal(set) var width: Int
    public internal(set) var height: Int
    public internal(set) var pixels: [UInt8]

    static let dimensionLimit = 4096
    static let pixelLimit = 786_432

    static func check(_ width: Int, _ height: Int) throws {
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
        guard (54...MediaBytes.resourceLimit).contains(data.count) else { throw MediaFailure.invalidImage }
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
                pixels.append(b[p + 2])
                pixels.append(b[p + 1])
                pixels.append(b[p])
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
                b.append(pixels[p + 2])
                b.append(pixels[p + 1])
                b.append(pixels[p])
            }
            b += repeatElement(0, count: row - width * 3)
        }
        return Data(b)
    }
}

/// Interleaved mono or stereo PCM. Edits always address complete frames.
public struct PCMBuffer: Sendable, Equatable {
    private static let sampleLimit = 1_200_000
    public let sampleRate: Int
    public let channels: Int
    public internal(set) var samples: [Int16]
    public var frameCount: Int { samples.count / channels }
    public var duration: Double { Double(frameCount) / Double(sampleRate) }

    public init(sampleRate: Int, channels: Int, samples: [Int16]) throws {
        guard samples.count <= Self.sampleLimit else { throw MediaFailure.limit }
        guard (8_000...96_000).contains(sampleRate), (1...2).contains(channels),
              !samples.isEmpty, samples.count % channels == 0 else { throw MediaFailure.invalidAudio }
        self.sampleRate = sampleRate
        self.channels = channels
        self.samples = samples
    }

    /// Decode little-endian RIFF/WAVE to interleaved Int16. Integer samples
    /// retain their most significant bits. Finite floats clip at full scale.
    public init(wav data: Data) throws {
        guard data.count <= MediaBytes.resourceLimit else { throw MediaFailure.limit }
        guard data.count >= 44 else { throw MediaFailure.invalidAudio }
        let b = Array(data)
        guard b.starts(with: "RIFF".utf8), b.u32(4) == b.count - 8, b[8..<12].elementsEqual("WAVE".utf8)
        else { throw MediaFailure.invalidAudio }
        var cursor = 12
        var format: Range<Int>?, payload: Range<Int>?
        while cursor < b.count {
            guard cursor <= b.count - 8 else { throw MediaFailure.invalidAudio }
            let size = b.u32(cursor + 4)
            let start = cursor + 8
            guard size >= 0, size <= b.count - start else { throw MediaFailure.invalidAudio }
            let id = b[cursor..<cursor + 4]
            if id.elementsEqual("fmt ".utf8) {
                guard size >= 16, format == nil else { throw MediaFailure.invalidAudio }
                format = start..<start + size
            } else if id.elementsEqual("data".utf8) {
                guard payload == nil else { throw MediaFailure.invalidAudio }
                payload = start..<start + size
            }
            cursor = start + size + (size & 1)
        }
        guard cursor == b.count, let format, let payload, !payload.isEmpty
        else { throw MediaFailure.invalidAudio }
        let start = format.lowerBound
        let channels = b.u16(start + 2), rate = b.u32(start + 4)
        let bits = b.u16(start + 14), width = bits / 8
        var tag = b.u16(start), valid = bits
        if tag == 0xfffe {
            // WAVE_FORMAT_EXTENSIBLE stores the format tag in the first
            // DWORD of a subtype GUID. Only accept the PCM/IEEE family.
            let tail: [UInt8] = [0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]
            guard format.count == 40, b.u16(start + 16) == 22,
                  b[(start + 28)..<format.upperBound].elementsEqual(tail)
            else { throw MediaFailure.invalidAudio }
            tag = b.u32(start + 24)
            valid = b.u16(start + 18)
            let mask = b.u32(start + 20)
            // Unspecified speakers, mono front center/left, or stereo L/R.
            guard mask == 0 || (channels == 1 ? mask == 4 || mask == 1 : mask == 3)
            else { throw MediaFailure.invalidAudio }
        } else {
            guard format.count == 16 || (format.count == 18 && b.u16(start + 16) == 0)
            else { throw MediaFailure.invalidAudio }
        }
        guard (tag == 1 && [8, 16, 24, 32].contains(bits) && valid > 0 && valid <= bits)
                || (tag == 3 && [32, 64].contains(bits) && valid == bits),
              (1...2).contains(channels), (8_000...96_000).contains(rate),
              b.u16(start + 12) == channels * width, b.u32(start + 8) == rate * channels * width,
              payload.count.isMultiple(of: channels * width)
        else { throw MediaFailure.invalidAudio }
        guard payload.count / width <= Self.sampleLimit else { throw MediaFailure.limit }

        // u32 returns a signed Int on wasm32. Preserve the high bit when
        // reading sample words, even for a negative float or the low half
        // of a 64-bit float.
        func word(_ offset: Int) -> UInt32 { UInt32(truncatingIfNeeded: b.u32(offset)) }
        var samples = [Int16]()
        samples.reserveCapacity(payload.count / width)
        for offset in stride(from: payload.lowerBound, to: payload.upperBound, by: width) {
            if tag == 1 {
                let raw: UInt32 = switch width {
                case 1: UInt32(b[offset] ^ 0x80) // 8-bit WAV is unsigned.
                case 2: UInt32(b.u16(offset))
                case 3: UInt32(b.u16(offset)) | UInt32(b[offset + 2]) << 16
                default: word(offset)
                }
                // Extensible PCM is left-aligned with zero padding below.
                guard raw.trailingZeroBitCount >= bits - valid else { throw MediaFailure.invalidAudio }
                samples.append(Int16(truncatingIfNeeded: (raw << (32 - bits)) >> 16))
            } else {
                let value = width == 4 ? Double(Float(bitPattern: word(offset)))
                    : Double(bitPattern: UInt64(word(offset)) | UInt64(word(offset + 4)) << 32)
                guard value.isFinite else { throw MediaFailure.invalidAudio }
                samples.append(Int16(clamping: Int((min(1, max(-1, value)) * 32_768).rounded())))
            }
        }
        try self.init(sampleRate: rate, channels: channels, samples: samples)
    }

    /// Encode rendered audio as signed, interleaved 16-bit PCM.
    public func wav() -> Data {
        var b = Array("RIFF".utf8)
        b.reserveCapacity(44 + samples.count * 2)
        b.put32(36 + samples.count * 2)
        b += "WAVEfmt ".utf8
        b.put32(16)
        b.put16(1)
        b.put16(channels)
        b.put32(sampleRate)
        b.put32(sampleRate * channels * 2)
        b.put16(channels * 2)
        b.put16(16)
        b += "data".utf8
        b.put32(samples.count * 2)
        for sample in samples { b.put16(Int(sample)) }
        return Data(b)
    }

    /// Peak magnitude of each horizontal column, including both stereo channels.
    public func peaks(columns: Int) -> [Double] {
        let count = min(max(1, columns), frameCount, 4_096)
        return (0..<count).map { column in
            let lo = Int(Int64(column) * Int64(frameCount) / Int64(count)) * channels
            let hi = Int(Int64(column + 1) * Int64(frameCount) / Int64(count)) * channels
            let peak = samples[lo..<hi].reduce(0) { max($0, abs(Int($1))) }
            return Double(peak) / 32_768
        }
    }
}
