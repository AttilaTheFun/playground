import Foundation

/// A sound made from independently editable oscillators and filtered noise.
/// All times are in seconds from the beginning of the sound. Channels are
/// zero-based. No part of this model needs the analyzed file at playback.
public struct SpectralSound: Equatable, Sendable {
    /// A point in a piecewise linear curve. Values between points interpolate.
    public struct Point: Equatable, Sendable {
        public var time: Double
        public var value: Double

        public init(_ time: Double, _ value: Double) {
            self.time = time
            self.value = value
        }
    }

    /// Time in seconds followed by the value at that time. KeyValuePairs
    /// keeps source order (and duplicate times for validation) and gives
    /// Swift one known pair of numeric types even for long recordings.
    public static func curve(_ points: KeyValuePairs<Double, Double>) -> [Point] {
        points.map { Point($0.key, $0.value) }
    }

    public struct Partial: Equatable, Sendable {
        /// Base frequency in Hz, peak amplitude and starting phase in radians.
        public var frequency: Double
        public var gain: Double
        public var phase: Double
        public var channel: Int
        /// Normalized amplitude from −1 to 1. Negative values invert phase.
        /// Silent outside its time range. An empty envelope plays at the
        /// specified gain throughout the sound.
        public var envelope: [Point]
        /// Ratio applied to the base frequency. End values extend in time.
        /// For example, 1 to 2 over one second glides up an octave.
        public var pitch: [Point]
        /// Phase zero is a rising sine crossing, the triangle's trough
        /// or the start of the positive half of a square wave.
        public var wave: Waveform

        public init(frequency: Double, gain: Double, phase: Double = 0, channel: Int = 0,
                    envelope: [Point] = [], pitch: [Point] = [], wave: Waveform = .sine) {
            self.frequency = frequency
            self.gain = gain
            self.phase = phase
            self.channel = channel
            self.envelope = envelope
            self.pitch = pitch
            self.wave = wave
        }
    }

    public struct NoiseBand: Equatable, Sendable {
        /// The two filter cutoffs in Hz. Gain is the RMS level of the band.
        public var low: Double
        public var high: Double
        public var gain: Double
        public var channel: Int
        public var envelope: [Point]

        public init(low: Double, high: Double, gain: Double, channel: Int = 0, envelope: [Point] = []) {
            self.low = low
            self.high = high
            self.gain = gain
            self.channel = channel
            self.envelope = envelope
        }
    }

    public var sampleRate: Int
    public var frames: Int
    public var channels: Int
    public var semitones: Double
    public var noiseGain: Double
    /// Estimated correlation of the stereo residual. Zero uses independent
    /// streams, +1 shares a stream and −1 inverts it in the right channel.
    public var noiseCorrelation: Double
    public var partials: [Partial]
    public var noise: [NoiseBand]
    public var duration: Double { Double(frames) / Double(sampleRate) }

    public init(sampleRate: Int, frames: Int, channels: Int = 1,
                semitones: Double = 0, noiseGain: Double = 1, noiseCorrelation: Double = 0,
                partials: [Partial], noise: [NoiseBand] = []) {
        self.sampleRate = sampleRate
        self.frames = frames
        self.channels = channels
        self.semitones = semitones
        self.noiseGain = noiseGain
        self.noiseCorrelation = noiseCorrelation
        self.partials = partials
        self.noise = noise
    }

    // The recipe reader and public API both accept untrusted values. Bound
    // total work too, so a long input can't request hundreds of full tracks.
    static let partialLimit = 128
    static let bandLimit = 24
    static let pointLimit = 8_192
    static let renderLimit = 48_000_000

    public func validate() throws {
        guard (8_000...96_000).contains(sampleRate), (1...2).contains(channels),
              (1...1_200_000 / channels).contains(frames),
              (-24...24).contains(semitones), (0...4).contains(noiseGain),
              (-1...1).contains(noiseCorrelation), (channels == 2 || noiseCorrelation == 0)
        else { throw MediaFailure.invalidSpectrum }
        guard partials.count <= Self.partialLimit, noise.count <= Self.bandLimit else { throw MediaFailure.limit }
        let nyquist = Double(sampleRate) * 0.5
        var budget = Self.pointLimit
        var work = Self.renderLimit
        func check(_ points: [Point], in range: ClosedRange<Double>) throws {
            guard points.count <= budget else { throw MediaFailure.limit }
            budget -= points.count
            var previous = -1
            for point in points {
                guard (0...duration + 0.000_001).contains(point.time), range.contains(point.value)
                else { throw MediaFailure.invalidSpectrum }
                let frame = Int((point.time * Double(sampleRate)).rounded())
                guard frame > previous else { throw MediaFailure.invalidSpectrum }
                previous = frame
            }
        }
        func checkLevel(_ envelope: [Point], channel: Int, gain: Double, signed: Bool = false) throws {
            guard envelope.count != 1, (0..<channels).contains(channel), (0...4).contains(gain)
            else { throw MediaFailure.invalidSpectrum }
            try check(envelope, in: signed ? -1...1 : 0...1)
            work -= interval(envelope).count
            guard work >= 0 else { throw MediaFailure.limit }
        }
        for tone in partials {
            guard (1...nyquist).contains(tone.frequency), abs(tone.phase) <= 2 * .pi
            else { throw MediaFailure.invalidSpectrum }
            try checkLevel(tone.envelope, channel: tone.channel, gain: tone.gain, signed: true)
            try check(tone.pitch, in: 0.001...1_000)
        }
        for band in noise {
            guard band.low >= 0, band.high <= nyquist, band.high - band.low >= 1
            else { throw MediaFailure.invalidSpectrum }
            try checkLevel(band.envelope, channel: band.channel, gain: band.gain)
        }
    }

    private func interval(_ envelope: [Point]) -> Range<Int> {
        guard let a = envelope.first, let b = envelope.last else { return 0..<frames }
        let rate = Double(sampleRate)
        return Int((a.time * rate).rounded())..<min(frames, Int((b.time * rate).rounded()) + 1)
    }

    /// Shift tones without changing the recording length. Oscillators fade
    /// out at Nyquist instead of folding aliases into the audible range.
    public func render() throws -> PCMBuffer {
        try validate()
        var mix = [Double](repeating: 0, count: frames * channels)
        for partial in partials where partial.gain > 0 {
            try Task.checkCancellation()
            emit(partial) { frame, value in
                mix[frame * channels + partial.channel] += value
            }
        }
        if noiseGain > 0 {
            for (index, band) in noise.enumerated() where band.gain > 0 {
                try Task.checkCancellation()
                emit(band, index: index) { frame, value in
                    mix[frame * channels + band.channel] += value * noiseGain
                }
            }
        }
        // A new random realization of a noise burst can have a higher
        // crest than the original. Use a soft knee only on overloaded
        // mixes, preserving ordinary samples and stereo balance.
        let overload = mix.contains { abs($0) > 1 }
        return try PCMBuffer(sampleRate: sampleRate, channels: channels, samples: mix.map { value in
            var sample = value
            if overload, abs(value) > 0.9 {
                sample = copysign(1 - 0.01 / (abs(value) - 0.8), value)
            }
            return Int16(clamping: Int((sample * 32_768).rounded()))
        })
    }

    func emit(_ band: NoiseBand, index: Int, receive: (Int, Double) -> Void) {
        let rate = Double(sampleRate), range = interval(band.envelope)
        var level = Curve(band.envelope, rate: rate)
        let samples = band.samples(rate: rate, range: range, seed: UInt32(index + 1), correlation: noiseCorrelation)
        for (i, frame) in range.enumerated() {
            receive(frame, samples[i] * band.gain * level.at(frame))
        }
    }

    /// Use the same oscillator for estimating an envelope, subtracting the
    /// resulting partial from the analysis signal and final playback.
    func emit(_ partial: Partial, receive: (Int, Double) throws -> Void) rethrows {
        let rate = Double(sampleRate), range = interval(partial.envelope)
        var level = Curve(partial.envelope, rate: rate)
        var ratio = Curve(partial.pitch, rate: rate)
        let hertz = partial.frequency * pow(2, semitones / 12)
        let base = hertz / rate
        if partial.wave != .sine && partial.pitch.isEmpty {
            // A running phase can slip to the wrong side of a square edge
            // even when the period is an exact integer number of frames.
            let gain = min(1, max(0, (0.5 - base) * 200))
            let offset = partial.phase / (2 * .pi)
            for frame in range {
                let cycles = Double(frame - range.lowerBound) * hertz / rate + offset
                let value = partial.wave.sample(cycles: cycles)
                try receive(frame, value * partial.gain * level.at(frame, directRamp: true) * gain)
            }
            return
        }
        var phase = partial.phase
        var frequency = base * ratio.at(range.lowerBound)
        for frame in range {
            let gain = min(1, max(0, (0.5 - frequency) * 200))
            let value = partial.wave == .sine ? sin(phase) : partial.wave.sample(cycles: phase / (2 * .pi))
            try receive(frame, value * partial.gain * level.at(frame) * gain)
            let next = base * ratio.at(frame + 1)
            phase += .pi * (frequency + next)
            if phase >= 2 * .pi { phase.formTruncatingRemainder(dividingBy: 2 * .pi) }
            frequency = next
        }
    }

    struct Curve {
        let points: [Point]
        let rate: Double
        var index = 0
        var left = 0
        var right = 0
        var value: Double
        var slope = 0.0

        init(_ curve: [Point], rate: Double) {
            self.points = curve
            self.rate = rate
            self.value = curve.first?.value ?? 1
            self.right = Int(((curve.first?.time ?? 0) * rate).rounded())
        }

        mutating func at(_ frame: Int, directRamp: Bool = false) -> Double {
            while frame >= right && index < points.count {
                left = right
                value = points[index].value
                index += 1
                if index < points.count {
                    right = Int((points[index].time * rate).rounded())
                    slope = (points[index].value - value) / Double(right - left)
                } else {
                    slope = 0
                }
            }
            // For a new fixed-shape oscillator, evaluate unit ramps as
            // exact frame ratios from the silent edge. Subtracting from
            // one can round a half-LSB the other way on long releases.
            if directRamp && index < points.count && right > left {
                if value == 0 && points[index].value == 1 { return Double(frame - left) / Double(right - left) }
                if value == 1 && points[index].value == 0 { return Double(right - frame) / Double(right - left) }
            }
            return value + Double(frame - left) * slope
        }
    }
}

extension Waveform {
    func sample(cycles: Double) -> Double {
        let phase = cycles - floor(cycles)
        switch self {
        case .sine: return sin(2 * .pi * phase)
        case .triangle: return 1 - 4 * abs(phase - 0.5)
        case .square: return phase < 0.5 ? 1 : -1
        }
    }
}

private extension SpectralSound.NoiseBand {
    /// A repeatable stream with two Butterworth sections at each cutoff.
    /// Normalize before the envelope so changing a cutoff doesn't retune gain.
    func samples(rate: Double, range: Range<Int>, seed: UInt32, correlation: Double) -> [Double] {
        var upper = Filter(hertz: high, rate: rate, highPass: false)
        var lower = Filter(hertz: low, rate: rate, highPass: true)
        var upper2 = upper, lower2 = lower
        var state = seed &* 0x9e3779b9
        let count = range.count
        let sharedGain = sqrt(abs(correlation)) * (channel == 1 && correlation < 0 ? -1 : 1)
        let privateGain = sqrt(1 - abs(correlation))
        // Both channels derive the common excitation from the same band
        // edges and absolute frame, even when their attacks differ.
        var shared = (UInt32(low * 1_000) &* 0x9e3779b9) ^ UInt32(high * 1_000)
        if sharedGain != 0 {
            for _ in 0..<range.lowerBound { shared = shared &* 1_664_525 &+ 1_013_904_223 }
        }
        var values = [Double]()
        values.reserveCapacity(count)
        var energy = 0.0
        for frame in -256..<count {
            state = state &* 1_664_525 &+ 1_013_904_223
            var value = Double(state) / 2_147_483_648 - 1
            if sharedGain != 0 {
                shared = shared &* 1_664_525 &+ 1_013_904_223
                value = privateGain * value + sharedGain * (Double(shared) / 2_147_483_648 - 1)
            }
            if high < rate * 0.5 { value = upper2.filter(upper.filter(value)) }
            if low > 0 { value = lower2.filter(lower.filter(value)) }
            if frame >= 0 {
                energy += value * value
                values.append(value)
            }
        }
        let normalization = sqrt(Double(count) / max(energy, 1e-20))
        for i in values.indices { values[i] *= normalization }
        return values
    }

    struct Filter {
        let b0, b1, a1, a2: Double
        var s1 = 0.0, s2 = 0.0

        init(hertz: Double, rate: Double, highPass: Bool) {
            let omega = 2 * Double.pi * hertz / rate
            let cosine = cos(omega)
            let alpha = sin(omega) / sqrt(2)
            let norm = 1 / (1 + alpha)
            b0 = 0.5 * (1 + (highPass ? cosine : -cosine)) * norm
            b1 = (highPass ? -2 : 2) * b0
            a1 = -2 * cosine * norm
            a2 = (1 - alpha) * norm
        }

        mutating func filter(_ input: Double) -> Double {
            let value = b0 * input + s1
            s1 = b1 * input - a1 * value + s2
            s2 = b0 * input - a2 * value
            return value
        }
    }
}
