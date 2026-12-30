public typealias StereoFrame = SIMD2<Float>

/// Build a value graph before playback. Each pull advances its body by
/// one stereo frame. Keep that graph alive across buffer boundaries.
public protocol Audio: Sendable {
    associatedtype Body
    var body: Body { get set }
    mutating func sample() -> StereoFrame
}

extension Audio where Body: Audio {
    public mutating func sample() -> StereoFrame { body.sample() }
}

extension Audio {
    public func mixed<Other: Audio>(with other: Other) -> AudioMix<Self, Other> {
        AudioMix(body: (self, other))
    }

    public func applying<Effect: AudioEffect>(_ effect: Effect) -> ProcessedAudio<Self, Effect> {
        ProcessedAudio(body: self, effect: effect)
    }

    /// Append signed, interleaved stereo to a reusable buffer. A nonfinite
    /// output silences the affected channel for just that sample.
    @inlinable public mutating func renderPCM16(frames count: Int, into pcm: inout [Int16]) {
        guard count > 0 else { return }
        func channel(_ value: Float) -> Int16 {
            guard value.isFinite else { return 0 }
            return Int16(min(1, max(-1, value)) * 32767)
        }
        for _ in 0..<count {
            let frame = sample()
            pcm.append(channel(frame.x))
            pcm.append(channel(frame.y))
        }
    }
}

public struct GeneratedAudio<State: Sendable>: Audio {
    public var body: State
    private let generate: @Sendable (inout State) -> StereoFrame

    public init(state: State, _ generate: @escaping @Sendable (inout State) -> StereoFrame) {
        body = state
        self.generate = generate
    }

    public mutating func sample() -> StereoFrame { generate(&body) }
}

/// Recorded frames at the stream's sample rate. End of clip is silence,
/// so an effect after a recording can keep playing its tail.
public struct RecordedAudio: Audio {
    public var body: [StereoFrame]
    public private(set) var cursor = 0

    public init(_ frames: [StereoFrame]) { body = frames }

    public mutating func sample() -> StereoFrame {
        guard cursor < body.count else { return .zero }
        defer { cursor += 1 }
        return body[cursor]
    }
}

public struct AudioMix<A: Audio, B: Audio>: Audio {
    public var body: (A, B)
    public mutating func sample() -> StereoFrame { body.0.sample() + body.1.sample() }
}

public protocol AudioEffect: Sendable {
    mutating func process(_ frame: StereoFrame) -> StereoFrame
}

public struct ProcessedAudio<Source: Audio, Effect: AudioEffect>: Audio {
    public var body: Source
    public var effect: Effect

    public mutating func sample() -> StereoFrame { effect.process(body.sample()) }
}

/// Equal-power pan for a centered signal. Zero preserves both channels.
public struct StereoLevel: AudioEffect {
    public let gains: StereoFrame

    public init(gain: Float = 1, pan: Float = 0) {
        let p = min(1, max(-1, pan))
        gains = StereoFrame((1 - p).squareRoot(), (1 + p).squareRoot()) * gain
    }

    @inlinable public func process(_ frame: StereoFrame) -> StereoFrame { frame * gains }
}

/// A filtered reflection that crosses to the other ear on each bounce.
/// Allocate the delay line once when constructing the effect.
public struct StereoEcho: AudioEffect {
    private var line: [StereoFrame]
    private var tap = 0
    private var tone = StereoFrame.zero
    private let feedback, level, brightness: Float

    public init(frames: Int, feedback: Float, level: Float, brightness: Float = 1) {
        line = Array(repeating: .zero, count: max(1, frames))
        self.feedback = min(0.999, max(0, feedback))
        self.level = level
        self.brightness = min(1, max(0, brightness))
    }

    public mutating func process(_ frame: StereoFrame) -> StereoFrame {
        let delayed = line[tap]
        let filtered = tone + (delayed - tone) * brightness
        if filtered.x.isFinite && filtered.y.isFinite {
            tone = filtered
        } else {
            // A large polarity change can overflow the difference even when
            // both samples are finite. Keep it out of the feedback history.
            let blend = tone * (1 - brightness) + delayed * brightness
            tone = [filtered.x.isFinite ? filtered.x : blend.x, filtered.y.isFinite ? filtered.y : blend.y]
        }
        let reflection = StereoFrame(tone.y, tone.x)
        let write = frame + feedback * reflection
        line[tap] = [write.x.isFinite ? write.x : 0, write.y.isFinite ? write.y : 0]
        if tap == line.count - 1 { tap = 0 } else { tap += 1 }
        return frame + level * reflection
    }
}
