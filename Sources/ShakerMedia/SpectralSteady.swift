import Foundation

/// A periodic source needs much less code than a set of overlapping
/// amplitude curves. A long FFT separates beating tones that merge within
/// one of the short windows used to track changing sounds. Refine the peaks
/// jointly, since one tone also contributes to its neighbors' projections.
extension SpectralSound {
    /// A short decimal control may wrap to a non-terminating decimal in
    /// ±π. Also try the equivalent phase or a small fraction of a turn.
    /// Keep the original rounding as the first choice, and verify either
    /// proposal against the complete PCM stream.
    static func phaseChoices(_ radians: Double) -> (primary: Double, alternate: Double) {
        let turn = 2 * Double.pi
        let phase = radians.remainder(dividingBy: turn)
        let primary = (phase * 100_000).rounded() / 100_000
        let shifted = phase > 0 ? phase - turn : phase + turn
        let other = (shifted * 100_000).rounded() / 100_000
        let tolerance = 0.5 / 100_000
        for divisor in 1...128 {
            let multiple = (phase / turn * Double(divisor)).rounded()
            let fraction = multiple / Double(divisor) * turn
            if abs(phase - fraction) <= tolerance { return (primary, fraction) }
        }
        // Prefer short decimal controls when one of the branches
        // would require additional digits.
        if abs(other) <= turn && abs(shifted - other) <= tolerance {
            let short = (other * 10_000).rounded() / 10_000 == other
            let precise = abs(shifted - other) < abs(phase - primary)
            if short || (precise && (primary * 10_000).rounded() / 10_000 != primary) {
                return (primary, other)
            }
        }
        return (primary, primary)
    }

    static func steadyTones(_ input: PCMBuffer, detail: Detail) throws -> SpectralSound? {
        guard input.frameCount >= 1_024 else { return nil }
        var tones = [(tone: Partial, alternate: Double)]()
        for channel in 0..<input.channels {
            try Task.checkCancellation()
            let values = stride(from: channel, to: input.samples.count, by: input.channels).map {
                Double(input.samples[$0]) / 32_768
            }
            guard let found = try SteadyFit.match(values, rate: Double(input.sampleRate),
                                                 limit: min(8, detail.voices), channel: channel) else { return nil }
            tones += found
        }
        guard !tones.isEmpty else { return nil }
        var proposal = SpectralSound(sampleRate: input.sampleRate, frames: input.frameCount,
                                     channels: input.channels, partials: tones.map(\.tone))
        if try proposal.render() == input { return proposal }
        // One extra pass for the whole bank, never a search over combinations.
        guard tones.contains(where: { $0.tone.phase != $0.alternate }) else { return nil }
        for i in tones.indices { proposal.partials[i].phase = tones[i].alternate }
        return try proposal.render() == input ? proposal : nil
    }
}

private struct SteadyFit {
    var frequency: Double
    var amplitude: Double
    var phase: Double

    static func match(_ samples: [Double], rate: Double, limit: Int, channel: Int) throws
        -> [(tone: SpectralSound.Partial, alternate: Double)]? {
        let count = samples.count
        let center = count / 2
        let energy = samples.reduce(0) { $0 + $1 * $1 }
        if energy == 0 { return [] }
        // Quickly reject attacks and long decays. Checking several short
        // pieces before the FFT also avoids most work for real recordings.
        let edge = count / 12
        for start in [0, count - edge] {
            let block = samples[start..<(start + edge)]
            let power = block.reduce(0) { $0 + $1 * $1 }
            guard power > energy * 0.002 else { return nil }
        }
        var size = 1024
        while size < 65_536 && size * 2 <= count { size *= 2 }
        var fft = SpectralWindow(size: size, padding: 2)
        fft.measure(samples, at: center)
        let peaks = fft.peaks(rate: rate, floor: 0, limit: limit + 1)
        guard !peaks.isEmpty, peaks.count <= limit else { return nil }
        let strength = peaks.reduce(0) { $0 + $1.amplitude * $1.amplitude }
        guard abs(strength * Double(count) * 0.5 / energy - 1) < 0.24 else { return nil }
        var estimates = peaks.map {
            SteadyFit(frequency: $0.frequency, amplitude: $0.amplitude, phase: 2 * .pi * $0.cycles)
        }
        // Work at the middle of the file to decouple phase and frequency.
        // Fit on a bounded, staggered subset, then check the entire file.
        let scale = 2 * Double.pi / rate
        let points = min(8192, count)
        // Multiply only the remainder to keep frame arithmetic safe on wasm32.
        func start(_ index: Int) -> Int {
            index * (count / points) + index * (count % points) / points
        }
        let indices = (0..<points).map { index in
            let first = start(index)
            let countHere = start(index + 1) - first
            return first + ((index * 1039 + index / 7) % countHere)
        }
        let n = estimates.count * 3
        var row = [Double](repeating: 0, count: n)
        for iteration in 0..<6 {
            try Task.checkCancellation()
            var system = SpectrumMatrix(size: n)
            var error = 0.0
            for i in indices {
                let dt = Double(i - center)
                var residual = samples[i]
                for (k, tone) in estimates.enumerated() {
                    let angle = tone.phase + (scale * tone.frequency) * dt
                    let sine = sin(angle), phaseSlope = tone.amplitude * cos(angle)
                    residual -= tone.amplitude * sine
                    row[3 * k] = sine
                    row[3 * k + 1] = phaseSlope
                    row[3 * k + 2] = phaseSlope * (dt / Double(count))
                }
                system.add(row, residual: residual)
                error += residual * residual
            }
            if iteration == 0 && error > 0.06 * energy * Double(points) / Double(count) { return nil }
            guard let change = system.solve() else { return nil }
            for k in estimates.indices {
                estimates[k].amplitude += change[3 * k]
                estimates[k].phase += change[3 * k + 1]
                estimates[k].frequency += change[3 * k + 2] / (scale * Double(count))
                guard (0.00001...4).contains(estimates[k].amplitude),
                      (1...(0.495 * rate)).contains(estimates[k].frequency),
                      estimates[k].phase.isFinite else { return nil }
            }
            if change.allSatisfy({ abs($0) < 1e-9 }) { break }
        }
        return estimates.map { tone in
            // Plain decimal controls are common in authored patches. Discard
            // small quantization errors before spelling them in the recipe.
            let hz = rounded(tone.frequency, places: 100_000)
            let initial = tone.phase - scale * hz * Double(center)
            let phases = SpectralSound.phaseChoices(initial)
            let partial = SpectralSound.Partial(frequency: hz, gain: rounded(tone.amplitude, places: 100_000),
                                                phase: phases.primary, channel: channel)
            return (partial, phases.alternate)
        }
    }

    private static func rounded(_ value: Double, places: Double) -> Double {
        (value * places).rounded() / places
    }
}

/// At most 24 coupled parameters. Accumulate just the lower triangle,
/// then factor it in place. Indistinguishable voices stop this attempt.
struct SpectrumMatrix {
    let n: Int
    var a: [Double]
    var b: [Double]

    init(size: Int) {
        n = size
        a = [Double](repeating: 0, count: n * n)
        b = [Double](repeating: 0, count: n)
    }

    mutating func add(_ row: [Double], residual: Double) {
        for i in row.indices {
            let factor = row[i]
            b[i] += factor * residual
            for j in 0...i { a[i * n + j] += factor * row[j] }
        }
    }

    mutating func solve() -> [Double]? {
        for i in 0..<n {
            for j in 0...i {
                var sum = a[i * n + j]
                for k in 0..<j { sum -= a[i * n + k] * a[j * n + k] }
                if i == j {
                    guard sum > 1e-12 else { return nil }
                    a[i * n + j] = sqrt(sum)
                } else {
                    a[i * n + j] = sum / a[j * n + j]
                }
            }
            for j in 0..<i { b[i] -= a[i * n + j] * b[j] }
            b[i] /= a[i * n + i]
        }
        for i in (0..<n).reversed() {
            for j in (i + 1)..<n { b[i] -= a[j * n + i] * b[j] }
            b[i] /= a[i * n + i]
        }
        return b
    }
}
