import Foundation

extension SpectralSound {
    /// A low fundamental can be close to the width of a tracking window.
    /// Try longer windows only if the first bank left substantial energy
    /// unexplained. Keep the new bank only if the final PCM render improves.
    func resolvingBass(_ input: PCMBuffer, residuals: [SpectralChannel], detail: Detail) throws -> Self {
        guard frames >= sampleRate, residuals.contains(where: { channel in
            channel.energy > 0 && channel.signal.reduce(0) { $0 + $1 * $1 } > channel.energy * 0.04
        }) else { return self }
        var next = Self(sampleRate: sampleRate, frames: frames, channels: channels, partials: [])
        var remaining = [SpectralChannel]()
        for index in 0..<channels {
            try Task.checkCancellation()
            var samples = stride(from: index, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            removeRecordingOffset(&samples, rate: sampleRate)
            var bank = SpectralChannel(samples, rate: sampleRate, channel: index, detail: detail)
            if bank.energy > 0 {
                guard let frequencies = try bank.resonances() else { return self }
                try bank.fit(frequencies, into: &next)
            }
            remaining.append(bank)
        }
        guard !next.partials.isEmpty else { return self }
        if channels == 2 { next.noiseCorrelation = remaining[0].correlation(with: remaining[1]) }
        for bank in remaining { try bank.texture(into: &next) }
        if next.noise.isEmpty { next.noiseCorrelation = 0 }
        let output: PCMBuffer
        do {
            if detail == .compact { next = try next.compacted(maximum: 96 * 1_024) }
            output = try next.render()
        } catch MediaFailure.limit {
            // A valid primary analysis must survive an optional fit that
            // needs too much work. Cancellation still propagates.
            return self
        }
        let previous = try ReconstructionScore(original: input, reproduction: render())
        let proposed = try ReconstructionScore(original: input, reproduction: output)
        return proposed.errorEnergy < previous.errorEnergy ? next : self
    }
}

private extension SpectralChannel {
    /// Average the power of recurring peaks over the sustained part of a
    /// note. Keep nearby low peaks together so a slow beat doesn't consume
    /// an entire bank of short, unrelated tones.
    func resonances() throws -> [Double]? {
        let n = min(size * 4, 16_384)
        guard release - onset >= Int(rate * 0.5), signal.count >= n else { return nil }
        var meter = SpectralWindow(size: n, padding: 2)
        let width = rate / Double(n * 2)
        var bands = [Double](repeating: 0, count: n + 1)
        var centroids = bands
        var bass = 0.0, power = 0.0
        for start in stride(from: 0, to: signal.count, by: n / 2) {
            try Task.checkCancellation()
            meter.measure(signal, at: start)
            bass += meter.energy(1..<Int(85 / width))
            power += meter.energy(1..<(n + 1))
            for item in meter.peaks(rate: rate, floor: peak * 0.001, limit: 40) {
                let j = Int((item.frequency / width).rounded())
                let weight = item.amplitude * item.amplitude
                bands[j] += weight
                centroids[j] += weight * item.frequency
            }
        }
        guard power > 0, bass > power * 0.1 else { return nil }
        var peaks = [(frequency: Double, power: Double)]()
        for j in 1..<n where bands[j] > bands[j - 1] && bands[j] >= bands[j + 1] {
            let energy = bands[j - 1] + bands[j] + bands[j + 1]
            let center = (centroids[j - 1] + centroids[j] + centroids[j + 1]) / energy
            peaks.append((center, energy))
        }
        peaks.sort { $0.power > $1.power }
        var result = [Double]()
        let minimum = (peaks.first?.power ?? 0) * 0.0007
        // Count two oscillators for each resonance and reserve room
        // for noise on both channels, even for the longest allowed input.
        let room = min(detail.voices, (SpectralSound.renderLimit / 2 / signal.count) - 9)
        for item in peaks where item.power >= minimum {
            let spacing = item.frequency < 80 ? 55.0 : 22.0
            if result.contains(where: { abs($0 - item.frequency) < spacing }) { continue }
            // Nearby low peaks form one modulated resonance. Center it
            // on their power centroid to minimize the required modulation.
            var carrier = item.frequency
            if item.frequency < 80 {
                let upper = Int(80 / width)
                let weight = bands[1...upper].reduce(0, +)
                if weight > 0 { carrier = centroids[1...upper].reduce(0, +) / weight }
            }
            result.append((carrier * 100).rounded() / 100)
            if result.count == room / 2 { break }
        }
        return result
    }

    mutating func fit(_ frequencies: [Double], into sound: inout SpectralSound) throws {
        let total = 1_840
        var used = 0
        for (i, hz) in frequencies.enumerated() {
            let interval = hz < 90 ? 0.012 : 0.05
            let count = max(1, min(800, Int(Double(release - onset) / (rate * interval))))
            let frames = (0...count).map { j in
                onset + Int((Double(j) * Double(release - onset) / Double(count)).rounded())
            }
            guard let levels = try ResonanceFit.amplitudes(signal, at: frames, frequency: hz, rate: rate)
            else { continue }
            // Rotate to the principal axis. A stationary phase usually
            // costs one envelope, a changing phase needs both components.
            var cosine = 0.0, sine = 0.0
            for x in levels {
                cosine += x.x * x.x - x.y * x.y
                sine += 2 * x.x * x.y
            }
            let shift = atan2(sine, cosine) * 0.5
            for phase in [shift, shift + Double.pi / 2] {
                let x = cos(phase), y = sin(phase)
                let curve = zip(frames, levels).map { TracePoint($0.0, $0.1.x * x + $0.1.y * y) }
                let maximum = curve.reduce(0.0) { max($0, abs($1.value)) }
                let limit = min(total - used - 6 * (frequencies.count - i - 1), 660)
                guard maximum > 0.000001, maximum <= 4, limit > 2 else { continue }
                let simplified = simplify(curve, tolerance: 0.035 * maximum, limit: limit)
                let points = simplified.map {
                    SpectralSound.Point(sampleTime($0.frame, rate), ($0.value / maximum * 1_000).rounded() / 1_000)
                }
                let tone = SpectralSound.Partial(frequency: hz, gain: (maximum * 1e6).rounded() / 1e6,
                                                  phase: (phase * 10_000).rounded() / 10_000,
                                                  channel: channel, envelope: points)
                var benefit = 0.0
                sound.emit(tone) { j, value in benefit += value * (2 * signal[j] - value) }
                guard benefit > energy * 0.0002 else { continue }
                sound.emit(tone) { j, value in signal[j] -= value }
                used += points.count
                sound.partials.append(tone)
            }
        }
    }
}
