import Foundation

/// Mix live keys and recorded Swift notes on a sample clock. WAV export
/// and the native keyboard use the same scheduler. Prepare the mixer before
/// starting an audio callback.
public struct InstrumentMixer: Sendable {
    public let instruments: [SampleInstrument]
    public let sampleRate: Int
    public var time: Double { frame / Double(sampleRate) }
    public var isPlaying: Bool { !voices.isEmpty }
    public var volume: Double = 0.72 {
        didSet { volume = volume.isFinite ? max(0, min(1, volume)) : 0 }
    }

    private static let block = 256
    private static let voiceLimit = InstrumentPerformance.noteLimit + 128
    private var voices = [Voice]()
    private var left = [Float](repeating: 0, count: block)
    private var right = [Float](repeating: 0, count: block)
    private var frame = 0.0

    public init(instruments: [SampleInstrument], sampleRate: Int = 44_100) throws {
        guard !instruments.isEmpty, (8_000...96_000).contains(sampleRate) else { throw MediaFailure.invalidAudio }
        self.instruments = instruments
        self.sampleRate = sampleRate
        voices.reserveCapacity(Self.voiceLimit)
    }

    private struct Voice: Sendable {
        let id, index: Int
        let start, offset, step: Double
        var off, fade: Double
    }

    /// Schedule a previously exported take from the current sample, with
    /// the original (unquantized) attack and release times. Either the whole
    /// take is accepted or the previous sound remains in place.
    public mutating func play(_ take: [InstrumentPerformance.Note], instrument: Int = 0) throws {
        guard instruments.indices.contains(instrument), !take.isEmpty,
              take.count <= InstrumentPerformance.noteLimit,
              take.allSatisfy({ event in
                  InstrumentPerformance.pitches.contains(event.pitch)
                      && (0...InstrumentPerformance.limit).contains(event.start)
                      && (0...InstrumentPerformance.limit).contains(event.duration)
              }) else { throw MediaFailure.invalidAudio }
        silence()
        for (number, event) in take.enumerated() {
            strike(event.pitch, instrument: instrument, voice: 1_000 + number,
                   at: time + event.start, hold: max(0.025, event.duration))
        }
    }

    /// Use the mixer's clock for start. An elapsed time skips an already
    /// heard portion when changing instruments. All times in seconds.
    @discardableResult
    public mutating func strike(_ pitch: Int, instrument: Int = 0, voice: Int,
                                at start: Double? = nil, elapsed: Double = 0, hold: Double? = nil) -> Bool {
        let at = start ?? time
        guard instruments.indices.contains(instrument), InstrumentPerformance.pitches.contains(pitch),
              at.isFinite, at <= time + InstrumentPerformance.limit + 1,
              elapsed.isFinite, elapsed >= 0,
              (0...InstrumentPerformance.limit).contains(hold ?? 0) else { return false }
        let sound = instruments[instrument]
        let speed = SampleInstrument.frequency(of: pitch) / sound.rootFrequency
        let location = elapsed * speed * Double(sound.buffer.sampleRate)
        guard location.isFinite else { return false }
        // A finished one-shot stays silent when the instrument changes.
        if sound.loop == nil, location >= Double(sound.buffer.frameCount) { return true }

        let rate = Double(sampleRate)
        let first = max(frame, (at * rate).rounded())
        let stop = hold.map { first + (max(0.003, $0) * rate).rounded() } ?? .infinity
        if voices.count == Self.voiceLimit {
            // Retire a release tail before dropping a scheduled attack.
            var tail: Int?
            for i in voices.indices where voices[i].off <= frame {
                if let t = tail, voices[t].off + voices[t].fade < voices[i].off + voices[i].fade { continue }
                tail = i
            }
            guard let tail else { return false }
            voices.remove(at: tail)
        }
        for i in voices.indices where voices[i].id == voice {
            voices[i].off = min(frame, voices[i].off)
            voices[i].fade = min(voices[i].fade, rate * 0.008)
        }
        voices.append(Voice(id: voice, index: instrument, start: first, offset: location,
                            step: speed * Double(sound.buffer.sampleRate) / rate,
                            off: stop, fade: sound.release * rate))
        return true
    }

    public mutating func release(voice: Int) {
        for i in voices.indices where voices[i].id == voice && voices[i].off.isInfinite {
            voices[i].off = max(frame, voices[i].start + Double(sampleRate) * 0.025)
        }
    }

    /// Retire pending attacks and quickly ramp down audible keys.
    public mutating func silence() {
        // Compact in place. Leave space for a fresh take, retaining up
        // to 128 recent tails and the full preallocated voice capacity.
        var keep = 0
        for i in voices.indices where voices[i].start < frame {
            var tail = voices[i]
            tail.off = min(frame, tail.off)
            tail.fade = min(tail.fade, Double(sampleRate) * 0.008)
            voices[keep] = tail
            keep += 1
        }
        if keep > 128 {
            for i in 0..<128 { voices[i] = voices[keep - 128 + i] }
            keep = 128
        }
        if keep < voices.count { voices.removeLast(voices.count - keep) }
    }

    /// Render small blocks for real-time output, without growing buffers.
    /// The destination receives consecutive stereo frames in −1…1.
    public mutating func render(frames: Int, write: (Int, Float, Float) -> Void) {
        guard frames > 0 else { return }
        var cursor = 0
        while cursor < frames {
            let count = min(frames - cursor, Self.block)
            for i in 0..<count { left[i] = 0; right[i] = 0 }
            let first = frame, end = frame + Double(count)
            var keep = 0
            for i in voices.indices {
                let voice = voices[i]
                if voice.off + voice.fade <= first { continue }
                if voice.start < end && !accumulate(voice, count: count) { continue }
                voices[keep] = voice
                keep += 1
            }
            if keep < voices.count { voices.removeLast(voices.count - keep) }
            let level = Float(volume)
            for i in 0..<count {
                write(cursor + i, Self.limit(left[i] * level), Self.limit(right[i] * level))
            }
            cursor += count
            frame = end
        }
    }

    /// Render a bounded chunk for offline preview or WAV export. A long
    /// performance can be streamed to a file one chunk at a time.
    public mutating func render(frames: Int) throws -> PCMBuffer {
        guard (1...600_000).contains(frames) else { throw MediaFailure.limit }
        var samples = [Int16]()
        samples.reserveCapacity(frames * 2)
        render(frames: frames) { _, l, r in
            samples.append(Int16((l * 32_767).rounded()))
            samples.append(Int16((r * 32_767).rounded()))
        }
        return try PCMBuffer(sampleRate: sampleRate, channels: 2, samples: samples)
    }

    private static func limit(_ value: Float) -> Float {
        let excess = abs(value) - 0.8
        guard excess > 0 else { return value }
        let level = 1 - 0.2 / (1 + 5 * excess)
        return value < 0 ? -level : level
    }

    private mutating func accumulate(_ voice: Voice, count: Int) -> Bool {
        let sound = instruments[voice.index]
        let buffer = sound.buffer, channels = buffer.channels
        let offset = max(0, Int(voice.start - frame))
        let age = max(0, frame - voice.start)
        let last = sound.loop?.upperBound ?? buffer.frameCount
        let first = sound.loop?.lowerBound ?? last
        let attack = Double(sampleRate) * 0.002
        let closing = voice.off + voice.fade
        for i in offset..<count {
            let at = frame + Double(i)
            if at >= closing { return false }
            let t = age + Double(i - offset)
            var position = voice.offset + t * voice.step
            if position >= Double(last) {
                guard first < last else { return false }
                position = Double(first) + (position - Double(first)).truncatingRemainder(dividingBy: Double(last - first))
            }
            let index = min(last - 1, Int(position))
            let next = index + 1 < last ? index + 1 : min(first, last - 1)
            let fraction = Float(position - Double(index))
            let envelope = min(1, min(t / attack, (closing - at) / voice.fade))
            let level = Float(sound.gain * envelope / 32_768)
            let a = index * channels, b = next * channels
            let l = Float(buffer.samples[a]), r = Float(buffer.samples[a + channels - 1])
            left[i] += (l + fraction * (Float(buffer.samples[b]) - l)) * level
            right[i] += (r + fraction * (Float(buffer.samples[b + channels - 1]) - r)) * level
        }
        return true
    }
}
