import Foundation

extension SpectralChannel {
    /// A pluck can peak and decay in less than one pitch-tracking window.
    /// Before estimating noise, try a few short, independently editable
    /// resonances near the strongest remaining attack. Keep a resonance
    /// only when subtracting the actual rendered oscillator saves energy.
    mutating func attacks(into sound: inout SpectralSound, available: Int) throws {
        guard size >= 256, signal.count >= size, energy > 0 else { return }
        // Locate impacts over the entire recording. A fast attack can
        // straddle a block boundary, or be smaller than its ringing tail.
        // Use a sliding quarter-window to decide how finely to search.
        let fineStep = size / 64
        let fine = stride(from: 0, to: signal.count, by: fineStep).map { start in
            signal[start..<min(start + fineStep, signal.count)].reduce(0) { $0 + $1 * $1 }
        }
        let residual = fine.reduce(0, +)
        guard residual > energy * 0.001 else { return }
        var peak = 0.0, local = 0.0
        for i in fine.indices {
            local += fine[i]
            if i >= 16 { local -= fine[i - 16] }
            peak = max(peak, local)
        }
        let strike = peak > residual / 8
        let block = strike ? fineStep : 2 * fineStep
        // Only a concentrated residual gets extra short voices. Reserve
        // a whole recording per sustained voice and all nine noise bands.
        // An attack spans at most one analysis window plus its endpoint.
        let voices = sound.partials.count { $0.channel == channel }
        let work = SpectralSound.renderLimit / sound.channels - (voices + 9) * signal.count
        let desired = strike ? min(available + 12, 36) : min(available, 12)
        let limit = min(desired, work / (size + 1), SpectralSound.partialLimit / sound.channels - voices)
        guard limit > 0 else { return }
        var powers = strike ? fine : stride(from: 0, to: fine.count, by: 2).map {
            fine[$0] + ($0 + 1 < fine.count ? fine[$0 + 1] : 0)
        }
        func measure(_ values: [Double], at start: Int) -> Double {
            values[start..<min(start + block, values.count)].reduce(0) { $0 + $1 * $1 }
        }
        var windows = [size / 32, size / 16, size / 8, size / 4, size / 2, size]
            .filter { $0 >= 32 }.map { SpectralWindow(size: $0, padding: 2) }
        // A very short resonance needs little integrated energy to be
        // audible. Verify that the quantized patch actually removes it.
        let floor = energy * 0.000_02
        var hits = [Attack]()
        for _ in 0..<limit {
            try Task.checkCancellation()
            guard let index = powers.indices.max(by: { powers[$0] < powers[$1] }),
                  powers[index] > floor else { break }
            let center = min(signal.count - 1, index * block + block / 2)
            var leading: Attack?
            for i in windows.indices {
                let n = windows[i].size
                let radius = n / 2
                // A strike can rise much faster than its resonance decays.
                let shapes = strike
                    ? [(radius / 4, radius), (radius / 2, radius), (radius, radius), (radius, radius / 2)]
                    : [(radius, radius)]
                let range = strike ? 2 : 1
                for position in -range...range {
                    let shift = position * (n / 8)
                    let at = center + shift
                    guard (onset...release).contains(at) else { continue }
                    windows[i].measure(signal, at: at)
                    let peaks = windows[i].peaks(rate: rate, floor: 0, limit: 2)
                    for peak in peaks where peak.fraction > 0.035 && peak.frequency < 0.49 * rate {
                        for (rise, fall) in shapes {
                            if let hit = attack(at: at, rise: rise, fall: fall, hertz: peak.frequency),
                               hit.benefit > max(floor * 1.25, leading?.benefit ?? 0) { leading = hit }
                        }
                    }
                }
            }
            guard let seed = leading else { break }
            let best = strike ? refine(seed) : seed
            var benefit = 0.0
            sound.emit(best.tone) { i, value in benefit += value * (2 * signal[i] - value) }
            guard benefit > floor else { break }
            sound.emit(best.tone) { i, value in signal[i] -= value }
            hits.append(best)
            for k in (best.first / block)...(best.last / block) {
                powers[k] = measure(signal, at: k * block)
            }
        }
        // Nearby attacks overlap. Subtract all but one voice, then refit
        // that voice against its neighbors. Compare the actual rendered
        // energy before accepting any change, including the phase.
        for _ in 0..<2 {
            for i in hits.indices.reversed() {
                try Task.checkCancellation()
                let p = hits[i]
                var old = 0.0
                sound.emit(p.tone) { j, sample in
                    signal[j] += sample
                    old += sample * (2 * signal[j] - sample)
                }
                if let refit = attack(at: p.center, rise: p.rise, fall: p.fall, hertz: p.tone.frequency) {
                    let next = refine(refit)
                    var benefit = 0.0
                    sound.emit(next.tone) { j, sample in benefit += sample * (2 * signal[j] - sample) }
                    if benefit > old { hits[i] = next }
                }
                sound.emit(hits[i].tone) { j, sample in signal[j] -= sample }
            }
        }
        sound.partials += hits.map(\.tone)
    }

    struct Attack {
        var first: Int
        var last: Int
        var tone: SpectralSound.Partial
        var center: Int
        var rise: Int
        var fall: Int
        var benefit: Double
    }

    /// Improve timing and tuning independently at progressively finer
    /// scales. Each candidate solves gain and phase analytically again.
    private func refine(_ original: Attack) -> Attack {
        var best = original
        for scale in [4, 8, 16, 32] {
            let radius = max(best.rise, best.fall)
            let delta = max(1, radius / scale)
            let step = rate / Double(radius * scale)
            enum Axis { case center, rise, fall, frequency }
            for axis in [Axis.center, .rise, .fall, .frequency] {
                let p = best
                for sign in [-1, 1] {
                    let center = p.center + (axis == .center ? sign * delta : 0)
                    let rise = p.rise + (axis == .rise ? sign * delta : 0)
                    let fall = p.fall + (axis == .fall ? sign * delta : 0)
                    let hz = p.tone.frequency + (axis == .frequency ? Double(sign) * step : 0)
                    guard (onset...release).contains(center), min(rise, fall) >= 4,
                          max(rise, fall) <= size / 2, rise + fall >= size / 32,
                          let fit = attack(at: center, rise: rise, fall: fall, hertz: hz),
                          fit.benefit > best.benefit else { continue }
                    best = fit
                }
            }
        }
        return best
    }

    /// Fit both sine and cosine to a single triangular amplitude envelope.
    /// This also handles a recording that starts in the middle of an impact.
    func attack(at center: Int, rise: Int, fall: Int, hertz: Double) -> Attack? {
        let first = max(onset, center - rise), last = min(release, center + fall)
        guard last - first >= 16, hertz >= 1, hertz < rate * 0.49 else { return nil }
        func level(_ frame: Int) -> Double {
            1 - Double(abs(frame - center)) / Double(frame < center ? rise : fall)
        }
        let hz = (hertz * 100).rounded() / 100
        let angular = 2 * Double.pi * hz / rate
        let stepSine = sin(angular), stepCosine = cos(angular)
        var sine = 0.0, cosine = 1.0
        var ss = 0.0, sc = 0.0, cc = 0.0, xs = 0.0, xc = 0.0
        for i in first...last {
            let weight = level(i)
            let a = sine * weight, b = cosine * weight
            ss += a * a
            sc += a * b
            cc += b * b
            xs += a * signal[i]
            xc += b * signal[i]
            let next = sine * stepCosine + cosine * stepSine
            cosine = cosine * stepCosine - sine * stepSine
            sine = next
        }
        let determinant = ss * cc - sc * sc
        guard determinant > 1e-10 else { return nil }
        let s = (xs * cc - sc * xc) / determinant
        let c = (xc * ss - sc * xs) / determinant
        let gain = (hypot(s, c) * 1_000_000).rounded() / 1_000_000
        guard gain > 0, gain <= 4 else { return nil }
        let levels = [first, center, last].enumerated().compactMap { k, frame -> SpectralSound.Point? in
            if k == 1 && (frame == first || frame == last) { return nil }
            let value = level(frame)
            return .init(sampleTime(frame, rate), (value * 10_000).rounded() / 10_000)
        }
        let phase = (atan2(c, s) * 100_000).rounded() / 100_000
        let tone = SpectralSound.Partial(frequency: hz, gain: gain, phase: phase, channel: channel, envelope: levels)
        return Attack(first: first, last: last, tone: tone, center: center,
                      rise: rise, fall: fall, benefit: s * xs + c * xc)
    }
}
