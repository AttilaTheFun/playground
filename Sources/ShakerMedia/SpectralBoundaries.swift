import Foundation

extension SpectralSound {
    /// A tone can start or stop at a nonzero sample, causing a brief tick.
    /// Refit the surrounding controls and check for air preceding a strike.
    /// This is an optional analysis pass, never applied during playback.
    func smoothingBoundaries(_ input: PCMBuffer) throws -> Self {
        guard sampleRate >= 24_000, frames >= sampleRate / 6, !partials.isEmpty,
              sampleRate == input.sampleRate, frames == input.frameCount, channels == input.channels,
              !noise.isEmpty || partials.contains(where: { $0.frequency < 1_500 && $0.envelope.count > 1 })
        else { return self }
        try Task.checkCancellation()
        try validate()
        let onset = try attackTime(input)
        let trim = !noise.isEmpty && (7..<50).contains(onset)
        let head = min(frames, sampleRate * 3 / 10 + 1)
        // Noise normalization depends on its full duration. Do not truncate
        // a longer band for this comparison or move sustained noise.
        guard noise.allSatisfy({ ($0.envelope.last?.time ?? .infinity) <= 0.30 }),
              let current = try attackSamples(head) else { return self }

        var trial = self
        try trial.refitEdges(input.samples, current)
        guard trial != self || trim else { return self }
        let reference = AttackBands(input.samples, rate: sampleRate, channels: channels, onset: onset)
        let before = AttackBands(current, rate: sampleRate, channels: channels, onset: onset)
        if trim { trial.delayAir(onset, reference, before) }
        guard trial != self, trial.literal().utf8.count <= literal().utf8.count else { return self }
        do { try trial.validate() }
        catch MediaFailure.invalidSpectrum { return self }
        catch MediaFailure.limit { return self }
        guard let candidate = try trial.attackSamples(head) else { return self }
        var improvement: Int64 = 0
        for i in candidate.indices {
            let target = Int64(input.samples[i])
            let a = target - Int64(current[i]), b = target - Int64(candidate[i])
            improvement += (a - b) * (a + b)
        }
        guard improvement > 0 else { return self }
        let after = AttackBands(candidate, rate: sampleRate, channels: channels, onset: onset)
        guard reference.accepts(before, after) else { return self }

        // Only promising changes need a full render. Both heads stay below
        // the soft knee, so changing the head cannot alter the tail.
        let old = try render()
        var samples = old.samples
        samples.replaceSubrange(0..<candidate.count, with: candidate)
        let new = try PCMBuffer(sampleRate: sampleRate, channels: channels, samples: samples)
        let updated = try AddedNoise.measure(input, new).score
        if updated == 1 { return trial }
        return try updated >= AddedNoise.measure(input, old).score ? trial : self
    }

    /// First millisecond at 10% of the loudest block's RMS. Cap the search
    /// window because a distant entrance is outside this pass's scope.
    private func attackTime(_ input: PCMBuffer) throws -> Int {
        let width = (sampleRate / 1_000) * channels
        var peak = 0.0, start = [Double]()
        for i in stride(from: 0, to: input.samples.count, by: width) {
            if i % (width * 128) == 0 { try Task.checkCancellation() }
            var power = 0.0
            for j in i..<min(input.samples.count, i + width) {
                let x = Double(input.samples[j])
                power += x * x
            }
            if start.count < 50 { start.append(power) }
            peak = max(peak, power)
        }
        return start.firstIndex { $0 > peak * 0.01 } ?? 50
    }

    private func attackSamples(_ count: Int) throws -> [Int16]? {
        var head = self
        head.frames = count
        var mix = [Double](repeating: 0, count: count * channels)
        for tone in partials where (tone.envelope.first?.time ?? 0) < head.duration {
            try Task.checkCancellation()
            head.emit(tone) { i, x in mix[i * channels + tone.channel] += x }
        }
        for (index, band) in noise.enumerated() {
            try Task.checkCancellation()
            head.emit(band, index: index) { i, x in mix[i * channels + band.channel] += x * noiseGain }
        }
        guard !mix.contains(where: { abs($0) > 0.9 }) else { return nil }
        return mix.map { Int16(($0 * 32_768).rounded()) }
    }

    /// Keep a short lead-in when the early noise already exceeds the
    /// recorded energy by half. Never add a band or a control point.
    private mutating func delayAir(_ onset: Int, _ target: AttackBands, _ current: AttackBands) {
        let start = Double(onset - 6) / 1_000
        for i in noise.indices {
            let band = noise[i]
            guard band.low >= 1_200, let first = band.envelope.first, first.time < start else { continue }
            let k = band.low < 2_000 ? 0 : band.low < 4_000 ? 1 : 2
            guard current.lead[k] > 1.5 * target.lead[k] else { continue }
            let tail = band.envelope.drop(while: { $0.time <= start })
            if tail.count >= 2 { noise[i].envelope = [Point(start, 0)] + tail }
        }
    }

    private mutating func refitEdges(_ input: [Int16], _ current: [Int16]) throws {
        var head = self
        head.frames = sampleRate * 4 / 25
        let rate = Double(sampleRate), count = head.frames * channels
        let peak = input.prefix(count).reduce(0) { max($0, abs(Int($1))) }
        let minimum = max(0.001, Double(peak) * 0.004 / 32_768)
        for channel in 0..<channels {
            var error = stride(from: channel, to: count, by: channels).map {
                Double(Int(input[$0]) - Int(current[$0])) / 32_768
            }
            var jumps = Set<Int>(), tracks = [AttackTrack]()
            for (k, var tone) in head.partials.enumerated() where tone.channel == channel &&
                tone.frequency < 1_500 && tone.wave == .sine && tone.envelope.count >= 2 {
                try Task.checkCancellation()
                let knots = tone.envelope.map { Int(($0.time * rate).rounded()) }
                guard knots[1] < head.frames else { continue }
                let original = tone.envelope
                tone.envelope = [Point(original[0].time, 1), Point(original[knots.count - 1].time, 1)]
                var wave = [Double](repeating: 0, count: min(head.frames, knots[knots.count - 1] + 1))
                head.emit(tone) { j, x in wave[j] = x }
                tracks.append(AttackTrack(index: k, knots: knots, wave: wave))

                // Reject ordinary attacks. The discontinuity must be present
                // in the error and stand above local second differences.
                for j in [0, knots.count - 1] {
                    let at = knots[j], outside = at + (j == 0 ? -1 : 1)
                    guard at > 0, outside < head.frames else { continue }
                    let step = abs(wave[at] * original[j].value)
                    guard step > minimum, abs(error[at] - error[outside]) > 0.55 * step else { continue }
                    let radius = sampleRate / 1_500
                    let window = max(1, at - radius)..<min(head.frames - 1, at + radius)
                    var power = 0.0
                    for i in window {
                        let n = i * channels + channel
                        let d = Double(Int(input[n - channels]) - 2 * Int(input[n]) + Int(input[n + channels]))
                        power += d * d
                    }
                    if step * step * Double(window.count) > 9 * power / (32_768 * 32_768) { jumps.insert(at) }
                }
            }
            guard !jumps.isEmpty else { continue }
            for pass in 0..<4 {
                try Task.checkCancellation()
                for i in tracks.indices {
                    let track = tracks[pass.isMultiple(of: 2) ? i : tracks.count - i - 1]
                    track.adjust(&partials[track.index].envelope, original: head.partials[track.index].envelope,
                                 jumps: jumps, rate: sampleRate, error: &error)
                }
            }
        }
    }
}

private struct AttackTrack {
    let index: Int
    let knots: [Int]
    let wave: [Double]

    /// With phase fixed, changing a control by d adds d times the oscillator
    /// under a triangular window. Solve for that one scalar and penalize
    /// discontinuities at the flagged ends. Never extend the text precision.
    func adjust(_ envelope: inout [SpectralSound.Point], original: [SpectralSound.Point],
                jumps: Set<Int>, rate: Int, error: inout [Double]) {
        let radius = rate / 75
        for j in knots.indices {
            let mid = knots[j], lo = knots[max(0, j - 1)], hi = knots[min(j + 1, knots.count - 1)]
            if hi >= error.count { break }
            guard jumps.contains(where: { lo > $0 - radius && hi < $0 + radius }) else { continue }
            let edge = (j == 0 && mid > 0) || j == knots.count - 1
            if edge && (!jumps.contains(mid) || original[j].value == 0) { continue }
            let value = envelope[j].value
            let rise = 1 / Double(max(1, mid - lo)), fall = 1 / Double(max(1, hi - mid))
            func basis(_ i: Int) -> Double {
                if i < mid { return wave[i] * (Double(i - lo) * rise) }
                if i > mid { return wave[i] * (Double(hi - i) * fall) }
                return wave[i]
            }
            // Price one abrupt step like 1.5 ms of error at that level.
            var weight = edge ? 0.0015 * Double(rate) * wave[mid] * wave[mid] : 0
            var gradient = -value * weight
            for i in lo...hi {
                let u = basis(i)
                gradient += error[i] * u
                weight += u * u
            }
            guard weight > 1e-14 else { continue }
            let next = min(1, max(-1, value + gradient / weight))
            let length = String(original[j].value).utf8.count
            let scale = pow(10.0, Double(length - (next < 0 ? 3 : 2)))
            let rounded = (next * scale).rounded() / scale
            let delta = rounded - value
            guard delta * (2 * gradient - delta * weight) > 0 else { continue }
            for i in lo...hi { error[i] -= delta * basis(i) }
            envelope[j].value = rounded == 0 ? 0 : rounded
        }
    }
}

/// Compare short windows of stereo power, retaining both the first 5 ms
/// and the 20 ms attack. An average alone can hide a late puff or click.
private struct AttackBands {
    var lead = [Double](repeating: 0, count: 3)
    var snap = [Double](repeating: 0, count: 3)
    var strike = [Double](repeating: 0, count: 3)
    var top = [Double]()

    init(_ samples: [Int16], rate: Int, channels: Int, onset: Int) {
        let size = 256
        let bins = [1_500, 3_000, 6_000, min(12_000, rate * 2 / 5)].map { ($0 * size + rate / 2) / rate }
        var fft = SpectralWindow(size: size, padding: 1)
        top = .init(repeating: 0, count: onset + 100)
        let count = min(samples.count, (rate * top.count / 1_000 + size) * channels)
        for c in 0..<channels {
            let signal = stride(from: c, to: count, by: channels).map { Double(samples[$0]) / 32_768 }
            for ms in top.indices {
                fft.measure(signal, at: ms * rate / 1_000)
                top[ms] += fft.energy(bins[3]..<(size / 2))
                if ms >= onset + 20 { continue }
                for k in lead.indices {
                    let power = fft.energy(bins[k]..<bins[k + 1])
                    if ms < onset { lead[k] += power }
                    else {
                        strike[k] += power
                        if ms < onset + 5 { snap[k] += power }
                    }
                }
            }
        }
    }

    func accepts(_ before: Self, _ after: Self) -> Bool {
        // Allow at most half a dB more error in either attack window.
        func distance(_ x: Double, _ y: Double) -> Double {
            (max(x, y) + 1e-10) / (min(x, y) + 1e-10)
        }
        for i in 1...2 {
            if distance(snap[i], after.snap[i]) > 1.122 * distance(snap[i], before.snap[i]) ||
                distance(strike[i], after.strike[i]) > 1.122 * distance(strike[i], before.strike[i]) {
                return false
            }
        }
        func excess(_ other: Self) -> Double {
            top.indices.reduce(0.0) { $0 + max(0, other.top[$1] - top[$1]) }
        }
        // Require a real reduction in either clicks or premature air.
        let old = excess(before), new = excess(after)
        if new > old { return false }
        if old > 0 && new < old * 0.8 { return true }
        func leadError(_ sound: Self) -> Double {
            lead.indices.reduce(0.0) { $0 + abs(lead[$1] - sound.lead[$1]) }
        }
        return leadError(after) < leadError(before) * 0.8
    }
}
