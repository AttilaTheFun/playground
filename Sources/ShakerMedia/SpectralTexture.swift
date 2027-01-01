import Foundation

extension SpectralChannel {
    /// Measure after subtracting the oscillators. A centered voice can
    /// sit over unrelated left and right ambience.
    func correlation(with other: SpectralChannel) -> Double {
        var xx = 0.0, yy = 0.0, xy = 0.0
        for i in signal.indices {
            let x = signal[i], y = other.signal[i]
            xx += x * x
            yy += y * y
            xy += x * y
        }
        guard xx > 0, yy > 0 else { return 0 }
        let value = xy / sqrt(xx * yy)
        guard abs(value) >= 0.03 else { return 0 }
        return (value * 1_000).rounded() / 1_000
    }

    /// Represent the unpitched residual as changing energy in broad bands.
    /// Discard small fitting errors in tonal sounds to avoid adding hiss.
    func texture(into sound: inout SpectralSound) throws {
        let residual = signal.reduce(0) { $0 + $1 * $1 }
        guard residual > energy * max(0.0002, 2 * detail.tolerance * detail.tolerance) else { return }
        let first = sound.noise.count
        let share: Double
        if release - onset < 16 {
            sound.noise.append(click())
            share = 1
        } else {
            share = try estimateBands(into: &sound, residual: residual)
        }
        guard sound.noise.count > first else { return }

        // Window padding, filter overlap and the finite noise realization
        // all change the level. Match the combined energy after fitting.
        let measured = try textureSamples(sound, from: first).reduce(0) { $0 + $1 * $1 }
        let correction = sqrt(residual * share / max(1e-20, measured))
        for index in first..<sound.noise.count {
            let level = sound.noise[index].gain * correction
            sound.noise[index].gain = min(4, (level * 100_000).rounded() / 100_000)
        }
    }

    /// A click can be much shorter than any Fourier window. Keep its arrival
    /// and extent in one wideband noise envelope without retaining samples.
    private func click() -> SpectralSound.NoiseBand {
        let first = signal[onset] == 0 ? onset + 1 : onset
        let last = signal[release] == 0 ? release - 1 : release
        var points = [SpectralSound.Point]()
        if first > onset { points.append(.init(sampleTime(onset, rate), 0)) }
        points.append(.init(sampleTime(first, rate), 1))
        if last > first { points.append(.init(sampleTime(last, rate), 1)) }
        if last < release { points.append(.init(sampleTime(release, rate), 0)) }
        return .init(low: 0, high: rate / 2, gain: 1, channel: channel, envelope: points)
    }

    private func textureSamples(_ sound: SpectralSound, from start: Int) throws -> [Double] {
        var mix = [Double](repeating: 0, count: signal.count)
        for index in start..<sound.noise.count {
            try Task.checkCancellation()
            sound.emit(sound.noise[index], index: index) { frame, value in mix[frame] += value }
        }
        return mix
    }

    /// A Fourier window can straddle several milliseconds of digital
    /// silence. Keep both sides of a cut as adjacent envelope points when
    /// they fit, so a short burst doesn't cross the gap.
    private func bandFrames(step: Int, budget: Int) -> (frames: [Int], quiet: Set<Int>) {
        var times = [Int](), quiet = Set<Int>()
        var start = onset, previous = onset
        for frame in onset...release where signal[frame] != 0 {
            if frame - previous > step {
                guard quiet.count * 2 + 6 <= budget else {
                    return (sampleFrames(first: onset, last: release, step: step), [])
                }
                times += sampleFrames(first: start, last: previous, step: step)
                times += [previous + 1, frame - 1]
                quiet.insert(previous + 1)
                quiet.insert(frame - 1)
                start = frame
            }
            previous = frame
        }
        times += sampleFrames(first: start, last: release, step: step)
        return (times, quiet)
    }

    private func estimateBands(into sound: inout SpectralSound, residual: Double) throws -> Double {
        let nyquist = rate / 2
        let boundaries: [Double] = detail == .compact ? [0, 750, 3_000, 9_000] :
            [0, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000, 32_000]
        let edges = boundaries.filter { $0 <= nyquist - 1 } + [nyquist]
        var n = 64
        while n * 100 < Int(rate) { n *= 2 }
        let bins = edges.dropLast().map { Int(($0 * Double(n) / rate).rounded()) } + [n / 2 + 1]
        let perBand = 448 / (bins.count - 1)
        let (frames, quiet) = bandFrames(step: n / 4, budget: perBand)
        let radius = min(Int(rate) * 4 / (10 * n), frames.count / perBand)
        var window = SpectralWindow(size: n, padding: 1)
        func measure(_ samples: [Double]) throws -> [[Double]] {
            var powers = [[Double]](repeating: [], count: bins.count - 1)
            for frame in frames {
                try Task.checkCancellation()
                if quiet.contains(frame) {
                    for band in powers.indices { powers[band].append(0) }
                    continue
                }
                window.measure(samples, at: frame)
                for band in powers.indices {
                    powers[band].append(window.energy(bins[band]..<bins[band + 1]))
                }
            }
            return smoothed(powers, radius: radius)
        }

        var target = try measure(signal)
        var share = 1.0
        if residual < energy * 0.9 {
            share = try keepDiffuse(&target, frames: frames, edges: edges, residual: residual)
            guard share * residual > energy * 0.0001 else { return 0 }
        }
        let energies = target.map { $0.reduce(0, +) }
        let total = energies.reduce(0, +)
        let tolerance = max(0.055, 5 * detail.tolerance)
        let first = sound.noise.count
        var kept = [Int]()
        for band in target.indices where energies[band] > total * 0.001 {
            let values = frames.indices.map { TracePoint(frames[$0], sqrt(target[band][$0])) }
            if let curve = envelope(values, tolerance: tolerance, limit: perBand) {
                kept.append(band)
                sound.noise.append(.init(low: edges[band], high: edges[band + 1], gain: curve.gain,
                                         channel: channel, envelope: curve.points))
            }
        }
        guard !kept.isEmpty, detail != .compact else { return share }

        // Correct leakage between adjacent filters. Compare overlapping
        // windows so the fitted envelope follows spectral changes without
        // chasing individual random samples or adding new bands.
        let predicted = try measure(textureSamples(sound, from: first))
        for (offset, band) in kept.enumerated() {
            var levels = [TracePoint]()
            for j in frames.indices {
                var expected = 0.0, actual = 0.0
                for k in max(0, j - 2)...min(frames.count - 1, j + 2) {
                    let weight = Double(3 - abs(k - j))
                    expected += target[band][k] * weight
                    actual += predicted[band][k] * weight
                }
                let correction = min(2, max(0.5, sqrt(expected / max(1e-20, actual))))
                levels.append(.init(frames[j], sqrt(target[band][j]) * correction))
            }
            if let curve = envelope(levels, tolerance: tolerance, limit: perBand) {
                sound.noise[first + offset].gain = curve.gain
                sound.noise[first + offset].envelope = curve.points
            }
        }
        return share
    }

    /// The unfitted part of a ringing tone still has pitch. Do not spread
    /// that energy over a much wider band, or normalize the remaining noise
    /// back up to the power of the entire residual.
    private func keepDiffuse(_ target: inout [[Double]], frames: [Int], edges: [Double],
                             residual: Double) throws -> Double {
        var spectrum = SpectralWindow(size: size, padding: 1)
        let bins = edges.dropLast().map { Int(($0 * Double(size) / rate).rounded()) } + [size / 2 + 1]
        var original = 0.0, retained = 0.0
        var caps = Array(repeating: 0.0, count: target.count)
        var next = 0
        for (j, frame) in frames.enumerated() {
            if j == 0 || frame >= next {
                try Task.checkCancellation()
                next = frame + size / 4
                spectrum.measure(signal, at: frame)
                for b in target.indices {
                    let range = bins[b]..<bins[b + 1]
                    let powers = range.map { spectrum.energy($0..<($0 + 1)) }.sorted()
                    let lower = powers.prefix((powers.count + 1) / 2).reduce(0, +)
                    // For a noise spectrum the lower half contains about
                    // 15% of the energy. Give shaped noise some latitude.
                    caps[b] = min(1, lower * 8 / max(1e-20, spectrum.energy(range)))
                }
            }
            for b in target.indices {
                original += target[b][j]
                target[b][j] *= caps[b]
                retained += target[b][j]
            }
        }
        let fraction = retained / max(1e-20, original)
        let diffuse = residual * fraction
        let reliability = diffuse / max(1e-20, diffuse + 0.01 * (energy - residual))
        return fraction * reliability * reliability
    }

    /// Long clips can have many Fourier windows per editable point. Reduce
    /// random variation in each band before choosing points. Limit smoothing
    /// to 100 ms on either side and preserve sudden changes in total power.
    private func smoothed(_ bands: [[Double]], radius: Int) -> [[Double]] {
        guard radius >= 6 else { return bands }
        let count = bands[0].count
        var smooth = bands
        for i in 0..<count {
            let start = max(0, i - radius), end = min(count - 1, i + radius)
            var original = 0.0, total = 0.0
            for b in bands.indices {
                var power = 0.0, weight = 0.0
                for j in start...end {
                    let w = Double(radius + 1 - abs(j - i))
                    power += bands[b][j] * w
                    weight += w
                }
                smooth[b][i] = power / weight
                original += bands[b][i]
                total += smooth[b][i]
            }
            if total > 0 {
                let gain = min(original * 2, max(original * 0.75, total)) / total
                for b in bands.indices { smooth[b][i] *= gain }
            }
        }
        return smooth
    }
}
