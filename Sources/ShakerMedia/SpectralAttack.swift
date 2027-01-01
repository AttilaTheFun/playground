import Foundation

extension SpectralChannel {
    /// A pluck can peak and decay in less than one pitch-tracking window.
    /// Before estimating noise, try a few short, independently editable
    /// resonances near the strongest remaining attack. Keep a resonance
    /// only when subtracting the actual rendered oscillator saves energy.
    mutating func attacks(into sound: inout SpectralSound, available: Int) throws {
        guard available > 0, size >= 256, signal.count >= size, energy > 0 else { return }
        // Use the remaining voice budget for brief resonances. Balanced
        // keeps its smaller search budget for interactive use.
        let limit = detail == .balanced ? min(available, 5) : available
        let block = size / 32
        var powers = [Double]()
        let starts = Array(stride(from: 0, to: signal.count, by: block))
        func measure(_ values: [Double], at start: Int) -> Double {
            values[start..<min(start + block, values.count)].reduce(0) { $0 + $1 * $1 }
        }
        for start in starts { powers.append(measure(signal, at: start)) }
        guard powers.reduce(0, +) > energy * 0.001 else { return }
        var windows = [size / 8, size / 4, size / 2, size].map { SpectralWindow(size: $0, padding: 2) }
        for _ in 0..<limit {
            try Task.checkCancellation()
            guard let index = powers.indices.max(by: { powers[$0] < powers[$1] }),
                  powers[index] > energy * 0.0002 else { return }
            let center = min(signal.count - 1, starts[index] + block / 2)
            var best: Attack?
            for i in windows.indices {
                let n = windows[i].size
                for shift in [-n / 4, -n / 8, 0, n / 8, n / 4] {
                    let at = center + shift
                    guard (onset...release).contains(at) else { continue }
                    windows[i].measure(signal, at: at)
                    let peaks = windows[i].peaks(rate: rate, floor: 0, limit: 2)
                    for peak in peaks where peak.fraction > 0.07 && peak.frequency < 0.49 * rate {
                        // A strike rises much faster than its resonance
                        // decays. Try several shapes at the measured pitch,
                        // including a symmetric peak and a faster release.
                        let radius = n / 2
                        for (rise, fall) in [(radius / 4, radius), (radius / 2, radius),
                                             (radius, radius), (radius, radius / 2)] {
                            if let hit = attack(at: at, rise: rise, fall: fall, hertz: peak.frequency),
                               hit.benefit > max(energy * 0.00025, best?.benefit ?? 0) { best = hit }
                        }
                    }
                }
            }
            guard let best else { return }
            var benefit = 0.0
            sound.emit(best.tone) { i, value in benefit += value * (2 * signal[i] - value) }
            guard benefit > energy * 0.0002 else { return }
            sound.emit(best.tone) { i, value in signal[i] -= value }
            sound.partials.append(best.tone)
            for k in (best.first / block)...(best.last / block) {
                powers[k] = measure(signal, at: starts[k])
            }
        }
    }

    private struct Attack {
        var first: Int
        var last: Int
        var tone: SpectralSound.Partial
        var benefit: Double
    }

    /// Fit both sine and cosine to a single triangular amplitude envelope.
    /// This also handles a recording that starts in the middle of an impact.
    private func attack(at center: Int, rise: Int, fall: Int, hertz: Double) -> Attack? {
        let first = max(onset, center - rise), last = min(release, center + fall)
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
        return Attack(first: first, last: last, tone: tone, benefit: s * xs + c * xc)
    }
}
