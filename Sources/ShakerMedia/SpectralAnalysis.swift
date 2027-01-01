import Foundation

public extension MediaRecipe where Input == AudioInput {
    /// Replace only the dry input. Keep the effects editable and avoid
    /// baking them into the sound, which would apply them twice.
    func resynthesized(detail: SpectralSound.Detail = .balanced) throws -> Self {
        guard !isFrozen else { throw MediaFailure.frozen }
        let original = try renderInput()
        let sound = try SpectralSound(analyzing: original, detail: detail)
        return try replacing(source: .synthesized(sound))
    }
}

public extension SpectralSound {
    /// A concise patch, a moderate analysis or an extended bank of voices.
    enum Detail: String, CaseIterable, Sendable {
        case compact, balanced, detailed

        /// Starting oscillator budget per channel. A concentrated strike
        /// can use up to twelve more for its attack and ringing resonances,
        /// for at most 36 voices in Compact or Balanced and 44 in Detailed.
        public var voices: Int {
            switch self { case .compact: 24; case .balanced: 24; case .detailed: 32 }
        }
        var tolerance: Double {
            switch self { case .compact: 0.014; case .balanced: 0.012; case .detailed: 0.008 }
        }
    }

    /// Estimate an editable oscillator bank and noise envelopes from a sample.
    /// The original PCM is only used during this call. Analyze the channels
    /// independently so opposite-polarity stereo recordings do not disappear.
    init(analyzing input: PCMBuffer, detail: Detail = .balanced) throws {
        try self.init(analyzing: input, detail: detail, progress: { _ in })
    }

    /// Fractions mark completed analysis stages, never elapsed wall time.
    /// The caller decides how often to update its controls.
    init(analyzing input: PCMBuffer, detail: Detail, progress: (Double) -> Void) throws {
        self.init(sampleRate: input.sampleRate, frames: input.frameCount, channels: input.channels, partials: [])
        guard frames >= 16 else { throw MediaFailure.shortAudio }
        progress(0)
        if let exact = try Self.simpleWave(input) ?? Self.steadyTones(input, detail: detail) {
            self = exact
            progress(1)
            return
        }
        let step = 0.44 / Double(channels)
        var residuals = [SpectralChannel]()
        for channel in 0..<channels {
            try Task.checkCancellation()
            var samples = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            removeRecordingOffset(&samples, rate: sampleRate)
            var analysis = SpectralChannel(samples, rate: sampleRate, channel: channel, detail: detail)
            let base = 0.03 + step * Double(channel)
            progress(base)
            try analysis.extractTones(into: &self) { progress(base + step * $0) }
            residuals.append(analysis)
        }
        if channels == 2 { noiseCorrelation = residuals[0].correlation(with: residuals[1]) }
        for (i, residual) in residuals.enumerated() {
            progress(0.47 + 0.08 * Double(i) / Double(channels))
            try residual.texture(into: &self)
        }
        if noise.isEmpty { noiseCorrelation = 0 }
        guard !partials.isEmpty || !noise.isEmpty else { throw MediaFailure.silentAudio }
        try validate()
        if let exact = try Self.refineSweep(input, approximation: self) {
            self = exact
            progress(1)
            return
        }
        progress(0.55)
        if detail == .compact { self = try compacted() }
        self = try resolvingResonances(input, residuals: residuals, detail: detail)
        progress(0.64)
        self = try polishing(input, detail: detail)
        progress(0.73)
        self = try compactRinging(input, detail: detail)
        self = try restoringStrike(input, detail: detail)
        progress(0.83)
        self = try restoringPresence(input, detail: detail)
        progress(0.91)
        self = try addingBreath(input, detail: detail)
        self = try smoothingBoundaries(input)
        self = try extendingRelease(input, detail: detail)
        progress(0.96)
        self = try refiningModulation(input, detail: detail)
        progress(1)
    }
}

/// A recorder's DC offset should not become low-frequency noise. Accept a
/// nonzero mean only when it is stable across the recording. A short clip
/// with a single impact can also have a nonzero mean, so leave it alone.
func removeRecordingOffset(_ samples: inout [Double], rate: Int) {
    guard let first = samples.first else { return }
    if samples.allSatisfy({ $0 == first }) {
        if first != 0 { samples = [Double](repeating: 0, count: samples.count) }
        return
    }
    guard samples.count >= rate / 8 else { return }
    let mean = samples.reduce(0, +) / Double(samples.count)
    guard mean != 0 else { return }
    for quarter in 0..<4 {
        let section = (quarter * samples.count / 4)..<((quarter + 1) * samples.count / 4)
        let local = samples[section].reduce(0, +) / Double(section.count)
        guard abs(local - mean) <= abs(mean) * 0.2 else { return }
    }
    for i in samples.indices { samples[i] -= mean }
}

struct SpectralChannel {
    let rate: Double
    let channel: Int
    let detail: SpectralSound.Detail
    let size: Int
    let hop: Int
    let peak: Double
    let energy: Double
    var signal: [Double]
    let onset: Int
    let release: Int

    init(_ samples: [Double], rate: Int, channel: Int, detail: SpectralSound.Detail) {
        self.signal = samples
        self.rate = Double(rate)
        self.channel = channel
        self.detail = detail
        peak = samples.reduce(0) { max($0, abs($1)) }
        energy = samples.reduce(0) { $0 + $1 * $1 }
        let threshold = peak * 0.0001
        onset = max(0, (samples.firstIndex { abs($0) > threshold } ?? 0) - 1)
        release = min(samples.count - 1, (samples.lastIndex { abs($0) > threshold } ?? samples.count - 1) + 1)
        var window = 64
        while window * 2 <= samples.count && window * 30 < rate { window *= 2 }
        size = window
        hop = window / 8
    }

    mutating func extractTones(into sound: inout SpectralSound, progress: (Double) -> Void) throws {
        guard peak > 0 else { return }
        // A maximum-length channel plus nine full-length noise bands
        // can fit 31 tones within the renderer's work budget.
        let count = SpectralSound.renderLimit / sound.channels / signal.count - 9
        let initial = sound.partials.count
        let slots = max(0, min(count, detail.voices))
        let candidates = try tracks().prefix(slots)
        // Budget editable controls rather than growing the source in
        // proportion to the number of Fourier windows or the sample rate.
        let total = sound.channels == 2 ? 1_664 : 3_328
        // Short clips have enough observations for a joint refit. Reserve
        // a contour for each quiet harmonic, then spend the rest in
        // proportion to the cube root of its energy. Compact makes its
        // own choice later against the serialized source size.
        let weights = candidates.map { pow($0.power, 0.33) }
        let pooled = weights.reduce(0, +)
        let surplus = total - 18 * candidates.count
        for (index, item) in zip(candidates, weights).enumerated() {
            let (track, budget) = item
            progress(0.25 + 0.75 * Double(index) / Double(candidates.count))
            try Task.checkCancellation()
            let points = detail != .compact && Double(signal.count) <= rate * 3 && pooled > 0
                ? min(224, 18 + Int(Double(surplus) * budget / pooled))
                : min(224, total / max(1, candidates.count))
            let start = max(onset, track.first - size / 2)
            // The last complete window can finish up to one hop before
            // the recording ends. Continue its tones through that tail.
            let finish = track.first + (track.peaks.count - 1) * hop + size / 2
            let end = finish + hop > signal.count ? release : min(release, finish)
            guard end > start else { continue }
            // Leave room for short harmonics when a clip is too small to
            // represent a fine pitch curve for every voice.
            let weight = min(1.0, sqrt(track.power * Double(hop) / energy * 4))
            let pitch = detail == .compact ? min(
                5 + Int(Double(max(8, signal.count / 2_800)) * weight), points / 2
            ) : points / 2
            let tone = track.oscillator(rate: rate, hop: hop, start: start, end: end, channel: channel, limit: pitch)
            try extract(tone, range: start...end, sound: &sound, limit: points - tone.pitch.count)
        }
        // A short burst of broadband noise can have high-energy bins by
        // chance. Only follow transients when a sustained tone was found.
        if sound.partials.count > initial {
            try attacks(into: &sound, available: slots - (sound.partials.count - initial))
        }
    }

    func tracks() throws -> [SpectralTrack] {
        guard signal.count >= size, release - onset >= 16 else { return [] }
        var spectrum = SpectralWindow(size: size, padding: 2)
        var active = [SpectralTrack](), finished = [SpectralTrack]()
        let step = Double(hop) / rate
        let width = rate / Double(size)
        let floor = peak * detail.tolerance * 0.3
        let frames = (signal.count - size) / hop + 1
        func significant(_ track: SpectralTrack) -> Bool {
            let strength = track.peaks[track.strongest].fraction
            let minimum = strength > 0.2 ? 2 : (strength > 0.035 ? 4 : 7)
            return track.peaks.count >= min(frames, minimum) && track.power * Double(hop) > energy * 0.0001
        }
        for frame in 0..<frames {
            try Task.checkCancellation()
            let center = frame * hop + size / 2
            spectrum.measure(signal, at: center)
            let peaks = spectrum.peaks(rate: rate, floor: floor, limit: detail.voices)
            var next = [SpectralTrack]()
            for peak in peaks {
                var closest: Int?
                var distance = max(0.7 * width, peak.frequency * 0.04)
                for index in active.indices {
                    guard let previous = active[index].peaks.last else { continue }
                    let difference = abs(previous.frequency - peak.frequency)
                    if difference < distance {
                        distance = difference
                        closest = index
                    }
                }
                if let closest {
                    var track = active.remove(at: closest)
                    track.append(peak, step: step)
                    next.append(track)
                } else {
                    next.append(.init(frame: center, peak: peak))
                }
            }
            finished += active.filter(significant)
            if finished.count > detail.voices * 3 {
                finished.sort { $0.power > $1.power }
                finished.removeLast(finished.count - detail.voices)
            }
            active = next
        }
        finished += active.filter(significant)
        return Array(finished.sorted { $0.power > $1.power }.prefix(detail.voices))
    }

    /// Fit amplitude against the actual oscillator, using short overlapping
    /// windows. A longer FFT finds pitch, but would smear a fast attack.
    mutating func extract(_ oscillator: SpectralSound.Partial, range: ClosedRange<Int>,
                          sound: inout SpectralSound, limit: Int) throws {
        var reference = [Double](repeating: 0, count: range.count)
        let first = range.lowerBound, last = range.upperBound
        var tone = oscillator
        sound.emit(tone) { index, value in reference[index - first] = value }
        if !tone.pitch.isEmpty {
            // A chirp's frequency changes even inside a single FFT window.
            // Its fitted phase can carry a small constant offset. Project
            // onto sine and cosine to remove this bias before subtraction.
            var ss = 0.0, sc = 0.0, cc = 0.0, xs = 0.0, xc = 0.0
            var quadrature = tone
            quadrature.phase += .pi / 2
            sound.emit(quadrature) { index, c in
                let s = reference[index - first], x = signal[index]
                ss += s * s
                sc += s * c
                cc += c * c
                xs += x * s
                xc += x * c
            }
            let adjustment = atan2(xc * ss - xs * sc, xs * cc - xc * sc)
            if abs(adjustment) > 0.00001 && abs(adjustment) < 0.5 {
                tone.phase = ((tone.phase + adjustment) * 100_000).rounded() / 100_000
                sound.emit(tone) { index, value in reference[index - first] = value }
            }
        }
        let step = max(1, Int(rate * (detail == .detailed ? 0.00075 : 0.001)))
        let radius = min(range.count / 2, max(step * 2, Int(rate * 0.006)))
        var levels = [TracePoint]()
        for center in sampleFrames(first: first, last: last, step: step) {
            let edge = min(center - first, last - center)
            // Even at a cut, fit at least one millisecond when available.
            // The oscillator can cross zero on the very first sample.
            let span = edge < radius * 2 ? step : radius
            var match = 0.0, total = 0.0
            for i in max(first, center - span)...min(last, center + span) {
                let weight = Double(span + 1 - abs(i - center))
                let x = reference[i - first]
                match += weight * x * signal[i]
                total += weight * x * x
            }
            let level = max(0, min(peak * 2, match / max(0.001, total)))
            levels.append(.init(center, level))
        }
        guard let curve = envelope(levels, tolerance: detail.tolerance, limit: limit) else { return }
        tone.gain = curve.gain
        tone.envelope = curve.points
        var benefit = 0.0
        sound.emit(tone) { i, value in
            benefit += value * (2 * signal[i] - value)
            reference[i - first] = value
        }
        guard benefit > energy * 0.0002 else { return }
        for i in range { signal[i] -= reference[i - first] }
        sound.partials.append(tone)
    }

    func sampleFrames(first: Int, last: Int, step: Int) -> [Int] {
        Array(stride(from: first, to: last, by: step)) + [last]
    }

    func envelope(_ levels: [TracePoint], tolerance: Double, limit: Int)
        -> (gain: Double, points: [SpectralSound.Point])? {
        guard let maximum = levels.map(\.value).max(), maximum > 0.000005 else { return nil }
        let gain = (maximum * 100_000).rounded() / 100_000
        // Compare fractions of the peak. A linear fall from 1 to 0 has
        // exactly 1/8 left seven hops into an eight-hop release. Scaling
        // the tolerance instead can move that tie by an ulp as the
        // measured gain varies across native and WebAssembly builds.
        let normalized = levels.map { TracePoint($0.frame, $0.value / maximum) }
        let values = simplify(normalized, tolerance: tolerance, limit: limit)
        let points = values.map { point in
            let level = (point.value * 10_000).rounded() / 10_000
            return SpectralSound.Point(sampleTime(point.frame, rate), level)
        }
        return (gain, points)
    }
}
