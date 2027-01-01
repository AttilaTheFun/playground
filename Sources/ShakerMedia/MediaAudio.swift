import Foundation

public enum Waveform: String, Equatable, Sendable, CaseIterable {
    case sine, triangle, square
}

public enum AudioEffect: Equatable, Sendable {
    case gain(Double), fadeIn(Double), fadeOut(Double), reverse
    /// Fit the audio reaching this point, retaining the original performance.
    case reconstruct(SpectralSound.Detail)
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
        case .reverse, .reconstruct: break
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
        try Self.checkEffects(effects)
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

    public static func containsAnalysis(_ effects: [AudioEffect]) -> Bool {
        effects.contains { if case .reconstruct = $0 { true } else { false } }
    }

    public static func storing(_ output: PCMBuffer) -> Self {
        .wav(base64: output.wav().base64EncodedString())
    }

    /// During package discovery validate a synth without playing every oscillator.
    public func validateRecipe(_ effects: [AudioEffect]) throws {
        try Self.checkEffects(effects)
        var count: Int
        if case let .synthesized(sound) = self {
            try sound.validate()
            count = sound.frames
        } else {
            // Parsing the navigator and saving an edit must not run a Fourier analysis.
            count = try render([]).frameCount
        }
        for effect in effects {
            try effect.check()
            if case .reconstruct = effect, count < 16 { throw MediaFailure.shortAudio }
            if case let .trim(start, end) = effect {
                count = Int(end * Double(count)) - Int(start * Double(count))
                guard count > 0 else { throw MediaFailure.invalidEffect }
            }
        }
    }

    public func render(_ effects: [AudioEffect]) throws -> PCMBuffer {
        try Self.checkEffects(effects)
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

extension PCMBuffer {
    fileprivate mutating func apply(_ effect: AudioEffect) throws {
        let frames = frameCount
        try effect.check()
        switch effect {
        case .reconstruct(let detail):
            self = try SpectralSound.reconstructing(self, detail: detail).render()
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
