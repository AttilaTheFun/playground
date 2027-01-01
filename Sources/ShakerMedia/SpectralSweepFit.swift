import Foundation

extension SpectralSound {
    /// A single ridge sometimes represents an authored glide or linear ADSR.
    /// Keep the normal fit unless a small replacement reproduces every sample.
    static func refineSweep(_ input: PCMBuffer, approximation sound: Self) throws -> Self? {
        let last = input.frameCount - 1
        guard input.channels == 1, sound.channels == 1, input.sampleRate == sound.sampleRate,
              sound.frames == input.frameCount, (2_048...192_000).contains(last),
              sound.partials.count == 1, sound.noise.isEmpty, let tone = sound.partials.first,
              (0.01...1).contains(tone.gain), let start = tone.envelope.first, let end = tone.envelope.last,
              start.time < 0.02 * sound.duration, end.time > 0.98 * sound.duration else { return nil }
        let rate = Double(input.sampleRate)
        let span = Double(last) / rate
        let radians = 2 * Double.pi * span
        var initial = tone.frequency, final = initial
        var corners = [Int]()
        if tone.pitch.count == 2 {
            guard tone.envelope.allSatisfy({ $0.value > 0.95 }) else { return nil }
            initial *= tone.pitch[0].value
            final *= tone.pitch[1].value
        } else {
            guard tone.pitch.isEmpty, start.value < 0.1, end.value < 0.1 else { return nil }
            let trace = tone.envelope.map { TracePoint(Int(($0.time * rate).rounded()), $0.value) }
            let shape = simplify(trace, tolerance: 0.02, limit: 5)
            guard shape.count == 5, shape[1].value > 0.8, shape[1].value > shape[2].value,
                  abs(shape[2].value - shape[3].value) < 0.05 else { return nil }
            corners = shape.map(\.frame)
        }

        // Integrating a linear frequency gives a quadratic phase. Normalize
        // time to 0...1 to keep each parameter well scaled at any sample rate.
        let glide = corners.isEmpty
        var phase = tone.phase - 2 * .pi * initial * start.time
        var advance = initial * radians
        var bend = (final - initial) * radians / 2
        var row = [Double](repeating: 0, count: glide ? 4 : 8)
        var fit = row
        for _ in 0..<4 {
            try Task.checkCancellation()
            var matrix = SpectrumMatrix(size: row.count)
            var level = Curve(tone.envelope, rate: rate)
            var region = 0
            for frame in stride(from: 0, through: last, by: max(1, last / 32_768)) {
                if frame.isMultiple(of: 4_096) { try Task.checkCancellation() }
                if !glide {
                    // Keep each line clear of the imprecise FFT corners.
                    while region < 3 && frame >= corners[region + 1] { region += 1 }
                    let left = corners[region], right = corners[region + 1]
                    let inset = (right - left) / 6
                    if frame < left + inset || frame > right - inset { continue }
                }
                let t = Double(frame) / Double(last)
                let angle = phase + t * (advance + bend * t)
                let sine = sin(angle)
                // Amplitude is linear in the fitted parameters. Use the
                // quadrature component for small corrections to phase.
                row[0] = tone.gain * level.at(frame) * cos(angle)
                row[1] = row[0] * t
                if glide {
                    row[2] = sine
                    row[3] = row[1] * t
                } else {
                    // Attack starts at zero. Decay and release each have a
                    // slope and intercept, while sustain has one level.
                    row[2] = region == 0 ? sine * t : 0
                    row[3] = region == 1 ? sine : 0
                    row[4] = row[3] * t
                    row[5] = region == 2 ? sine : 0
                    row[6] = region == 3 ? sine : 0
                    row[7] = row[6] * t
                }
                matrix.add(row, residual: Double(input.samples[frame]) / 32_768)
            }
            guard let next = matrix.solve(), abs(next[0]) < 0.2, abs(next[1]) < 0.2,
                  !glide || abs(next[3]) < 0.2 else { return nil }
            fit = next
            phase += fit[0]
            advance += fit[1]
            if glide { bend += fit[3] }
            if abs(fit[0]) + abs(fit[1]) + (glide ? abs(fit[3]) : 0) < 1e-8 { break }
        }

        // Short authored decimal parameters commonly lie inside the PCM
        // quantization intervals. Try them only with a full renderer check.
        func rounded(_ x: Double) -> Double { (x * 100_000).rounded() / 100_000 }
        let hz = rounded(advance / radians)
        guard (1...0.495 * rate).contains(hz) else { return nil }
        let phases = phaseChoices(phase)
        var partial = Partial(frequency: hz, gain: rounded(fit[2]), phase: phases.primary)
        func exact(_ candidate: Partial) throws -> Self? {
            var patch = Self(sampleRate: input.sampleRate, frames: input.frameCount, partials: [candidate])
            guard (try? patch.validate()) != nil else { return nil }
            if try patch.render() == input { return patch }
            guard phases.alternate != phases.primary else { return nil }
            patch.partials[0].phase = phases.alternate
            return try patch.render() == input ? patch : nil
        }
        if glide {
            let destination = (advance + 2 * bend) / radians
            let slope = 2 * bend / (radians * span)
            for ratio in [rounded(destination) / hz, rounded(destination / hz), 1 + rounded(slope) * span / hz] {
                partial.pitch = [.init(0, 1), .init(sampleTime(last, rate), ratio)]
                if let match = try exact(partial) { return match }
            }
            return nil
        }

        // Intersections of four independently fitted lines recover the
        // integer frame boundaries even between zero crossings of the tone.
        let attack = fit[3] / (fit[2] - fit[4])
        let decay = (fit[5] - fit[3]) / fit[4]
        let release = (fit[5] - fit[6]) / fit[7]
        let stop = -fit[6] / fit[7]
        guard attack > 0, attack < decay, decay < release, release < stop, stop <= 1.01 else { return nil }
        func point(_ x: Double, _ value: Double) -> Point {
            .init(sampleTime(Int((x * Double(last)).rounded()), rate), value)
        }
        partial.gain = rounded(fit[2] * attack)
        guard partial.gain > 0 else { return nil }
        let sustain = rounded(fit[5] / partial.gain)
        partial.envelope = [.init(0, 0), point(attack, 1), point(decay, sustain), point(release, sustain), point(stop, 0)]
        return try exact(partial)
    }
}
