import Foundation

public enum Waveform: String, Equatable, Sendable, CaseIterable {
    case sine, triangle, square
}

public enum AudioEffect: Equatable, Sendable {
    case gain(Double), fadeIn(Double), fadeOut(Double), reverse
    /// Fractional positions in the signal at this point in the effect chain.
    case trim(start: Double, end: Double)

    func check() throws {
        switch self {
        case .trim(let start, let end):
            guard start >= 0, start < end, end <= 1 else { throw MediaFailure.invalidEffect }
        case .fadeIn(let seconds), .fadeOut(let seconds):
            guard seconds > 0, seconds <= 150 else { throw MediaFailure.invalidEffect }
        case .gain(let gain):
            guard (0...4).contains(gain) else { throw MediaFailure.invalidEffect }
        case .reverse: break
        }
    }
}

public enum AudioInput: MediaInput {
    public typealias Effect = AudioEffect
    public typealias Output = PCMBuffer
    case tone(frequency: Double, duration: Double, wave: Waveform)
    case wav(base64: String)
    case synthesized(SpectralSound)

    case resource(String)

    public var resourcePath: String? { if case .resource(let path) = self { path } else { nil } }

    public func validateReference(_ effects: [AudioEffect]) throws {
        guard let path = resourcePath else { throw MediaFailure.invalidResource }
        try MediaDocument.validatePath(path, suffix: ".wav")
        guard effects.count <= 24 else { throw MediaFailure.limit }
        for effect in effects { try effect.check() }
    }

    public static func decodingResource(_ bytes: Data) throws -> Self {
        .storing(try PCMBuffer(wav: bytes))
    }

    /// Validate before embedding, keeping the input precision and metadata.
    public static func embeddingImport(_ data: Data) throws -> Self {
        try checkEmbeddingSize(data)
        _ = try PCMBuffer(wav: data)
        return .wav(base64: data.base64EncodedString())
    }

    public static let initial = Self.tone(frequency: 440, duration: 1, wave: .sine)
    public var embedded: Bool { if case .wav = self { true } else { false } }

    public static func storing(_ output: PCMBuffer) -> Self {
        .wav(base64: output.wav().base64EncodedString())
    }

    /// During package discovery validate a synth without playing every oscillator.
    public func validateRecipe(_ effects: [AudioEffect]) throws {
        guard case let .synthesized(sound) = self else { _ = try render(effects); return }
        try sound.validate()
        guard effects.count <= 24 else { throw MediaFailure.limit }
        var count = sound.frames
        for effect in effects {
            try effect.check()
            if case let .trim(start, end) = effect {
                count = Int(end * Double(count)) - Int(start * Double(count))
                guard count > 0 else { throw MediaFailure.invalidEffect }
            }
        }
    }

    public func render(_ effects: [AudioEffect]) throws -> PCMBuffer {
        guard effects.count <= 24 else { throw MediaFailure.limit }
        var buffer: PCMBuffer
        switch self {
        case .resource: throw MediaFailure.missingResource
        case .synthesized(let patch):
            buffer = try patch.render()
        case let .tone(frequency, duration, wave):
            guard (20...12_000).contains(frequency), (0.01...20).contains(duration)
            else { throw MediaFailure.invalidAudio }
            let rate = 44_100
            let frames = Int((duration * Double(rate)).rounded())
            var samples = [Int16]()
            samples.reserveCapacity(frames)
            for i in 0..<frames {
                let phase = (Double(i) * frequency / Double(rate)).truncatingRemainder(dividingBy: 1)
                let value: Double = switch wave {
                case .sine: sin(2 * .pi * phase)
                case .triangle: 1 - 4 * abs(phase - 0.5)
                case .square: phase < 0.5 ? 1 : -1
                }
                // A short envelope avoids a click when the test tone begins and ends.
                let edge = min(1, Double(min(i, frames - 1 - i)) / 128)
                samples.append(Int16((value * 8_192 * edge).rounded()))
            }
            buffer = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
        case .wav(let base64):
            guard base64.utf8.count <= 3_300_000, let data = Data(base64Encoded: base64)
            else { throw MediaFailure.invalidAudio }
            buffer = try PCMBuffer(wav: data)
        }
        for effect in effects { try buffer.apply(effect) }
        return buffer
    }
}

/// Interleaved mono or stereo PCM. Edits always address complete frames.
public struct PCMBuffer: Sendable, Equatable {
    private static let sampleLimit = 1_200_000
    public let sampleRate: Int
    public let channels: Int
    public private(set) var samples: [Int16]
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
        guard data.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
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

    fileprivate mutating func apply(_ effect: AudioEffect) throws {
        let frames = frameCount
        try effect.check()
        switch effect {
        case .reverse:
            for frame in 0..<(frames / 2) {
                for c in 0..<channels {
                    samples.swapAt(frame * channels + c, (frames - 1 - frame) * channels + c)
                }
            }
        case let .trim(start, end):
            let first = Int(start * Double(frames)), last = Int(end * Double(frames))
            guard first < last else { throw MediaFailure.invalidEffect }
            samples = Array(samples[first * channels..<last * channels])
        case .gain(let gain):
            samples = samples.map { Int16(clamping: Int((Double($0) * gain).rounded())) }
        case .fadeIn(let seconds), .fadeOut(let seconds):
            let count = min(frames, max(1, Int(seconds * Double(sampleRate))))
            for n in 0..<count {
                let frame = effect == .fadeIn(seconds) ? n : frames - 1 - n
                let factor = Double(n) / Double(max(1, count - 1))
                for c in 0..<channels {
                    let i = frame * channels + c
                    samples[i] = Int16((Double(samples[i]) * factor).rounded())
                }
            }
        }
    }
}
