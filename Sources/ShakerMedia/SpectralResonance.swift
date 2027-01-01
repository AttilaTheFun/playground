import Foundation

extension SpectralSound {
    /// Nearby resonances can merge in a short tracking window. Try longer
    /// windows if the first bank left substantial energy unexplained. Keep
    /// the new bank only if its rendered PCM improves on the first.
    func resolvingResonances(_ input: PCMBuffer, residuals: [SpectralChannel], detail: Detail) throws -> Self {
        guard frames >= sampleRate, residuals.contains(where: { channel in
            channel.energy > 0 && channel.signal.reduce(0) { $0 + $1 * $1 } > channel.energy * 0.007
        }) else { return self }
        let steady = try fittingBank(input, detail: detail, struck: false)
        // A long analysis window can smear a fast attack. Spend extra
        // voices only when a tenth of a second holds more than three
        // times its share of the recording's energy. Sustained sounds
        // keep their original bank and voice budget.
        guard try concentrated(input, factor: 3) else { return steady }
        return try steady.fittingBank(input, detail: detail, struck: true)
    }

    func concentrated(_ input: PCMBuffer, factor: Double) throws -> Bool {
        let window = sampleRate / 10 * channels
        var peak = 0.0, total = 0.0
        for first in stride(from: 0, to: input.samples.count, by: window) {
            try Task.checkCancellation()
            let end = min(input.samples.count, first + window)
            let energy = input.samples[first..<end].reduce(0.0) { $0 + Double($1) * Double($1) }
            peak = max(peak, energy)
            total += energy
        }
        return peak * Double(input.samples.count) > factor * total * Double(window)
    }

    /// When only a short patch fits, a regular modulation grid can describe
    /// several nearby frequencies with fewer voices. Only search if the
    /// first reconstruction is near budget and leaves substantial error.
    func compactRinging(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard detail == .compact, frames >= sampleRate / 3, frames <= 3 * sampleRate,
              partials.count >= 8, try concentrated(input, factor: 2.5),
              literal().utf8.count >= input.samples.count / 6 else { return self }
        let previous = try ReconstructionScore(original: input, reproduction: render())
        guard Double(previous.errorEnergy) > 0.007 * Double(previous.originalEnergy) else { return self }
        return try fittingBank(input, detail: detail, struck: true, compactTarget: previous)
    }

    private func fittingBank(_ input: PCMBuffer, detail: Detail, struck: Bool,
                             compactTarget: ReconstructionScore? = nil) throws -> Self {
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
                guard let (frequencies, step) = try bank.resonances(struck: struck, short: compactTarget != nil)
                else { return self }
                try bank.fit(frequencies, into: &next, struck: struck, step: step)
            }
            remaining.append(bank)
        }
        guard !next.partials.isEmpty else { return self }
        if let compactTarget {
            // The compact alternative is purely tonal. Keep the original
            // texture whenever those voices alone cannot improve the fit.
            guard let fit = try next.fittingEnvelopes(input) else { return self }
            let trial = try ReconstructionScore(original: input, reproduction: fit.render())
            guard trial.errorEnergy < compactTarget.errorEnergy, trial.match > compactTarget.match else { return self }
            return fit
        }
        if channels == 2 { next.noiseCorrelation = remaining[0].correlation(with: remaining[1]) }
        for bank in remaining { try bank.texture(into: &next) }
        // Do not spend controls re-randomizing a residual whose peak
        // band RMS is below a single step of the source PCM.
        if struck { next.noise.removeAll { $0.gain * 32_768 < 1 } }
        if next.noise.isEmpty { next.noiseCorrelation = 0 }
        let error: Int64
        do {
            if detail == .compact {
                next = try next.compacted(maximum: 96 * 1_024)
            } else if struck {
                let bytes = try MediaDocument.audio(AudioRecipe(source: .synthesized(next))).swiftSource().utf8.count
                guard bytes <= 131_072 else { return self }
            }
            error = try next.squaredError(against: input)
        } catch MediaFailure.limit {
            // A valid primary analysis must survive an optional fit that
            // needs too much work. Cancellation still propagates.
            return self
        }
        // Compare an extra strike fit with the actual refined fallback.
        // Removing controls to meet a short patch budget can change which
        // bank is best once the remaining amplitudes have been refitted.
        let baseline = try struck ? polishing(input, detail: detail) : self
        return try error < baseline.squaredError(against: input) ? next : self
    }
}

private extension SpectralChannel {
    /// Average the power of recurring peaks over the sustained part of a
    /// note. Keep nearby low peaks together so a slow beat doesn't consume
    /// an entire bank of short, unrelated tones.
    func resonances(struck: Bool, short: Bool) throws -> ([Double], Double?)? {
        let n = min(size * 4, 16_384)
        guard release - onset >= Int(rate * (short ? 0.25 : 0.5)), signal.count >= n else { return nil }
        var meter = SpectralWindow(size: n, padding: 2)
        let width = rate / Double(n * 2)
        var bands = [Double](repeating: 0, count: n + 1)
        var centroids = bands
        for start in stride(from: 0, to: signal.count, by: n / 2) {
            try Task.checkCancellation()
            meter.measure(signal, at: start)
            for item in meter.peaks(rate: rate, floor: peak * 0.001, limit: 40) {
                let j = Int((item.frequency / width).rounded())
                let weight = item.amplitude * item.amplitude
                bands[j] += weight
                centroids[j] += weight * item.frequency
            }
        }
        var peaks = [(frequency: Double, power: Double)]()
        for j in 1..<n where bands[j] > bands[j - 1] && bands[j] >= bands[j + 1] {
            let energy = bands[j - 1] + bands[j] + bands[j + 1]
            let center = (centroids[j - 1] + centroids[j] + centroids[j + 1]) / energy
            peaks.append((center, energy))
        }
        peaks.sort { $0.power > $1.power }
        // Estimate typical spacing from the strongest distinct peaks.
        // Closer peaks need slower modulation to avoid absorbing one
        // another. Round to milliseconds for concise envelope times.
        var step: Double?
        if short {
            var centers = [Double]()
            for peak in peaks where centers.allSatisfy({ abs($0 - peak.frequency) > 32 }) {
                centers.append(peak.frequency)
                if centers.count == 8 { break }
            }
            centers.sort()
            let gaps = zip(centers, centers.dropFirst()).map { $1 - $0 }.sorted()
            guard !gaps.isEmpty else { return nil }
            step = max(4, min(12, (800 / gaps[gaps.count / 2]).rounded())) / 1_000
        }
        var result = [Double]()
        let minimum = (peaks.first?.power ?? 0) * (struck ? 0.00002 : 0.0007)
        // Count two oscillators for each resonance and reserve room
        // for noise on both channels, even for the longest allowed input.
        let room = min(detail.voices + (struck ? 12 : 0), (SpectralSound.renderLimit / 2 / signal.count) - 9)
        for item in peaks where item.power >= minimum {
            // A fast envelope can describe wider sidebands. Avoid
            // spending separate pairs on the same modulated resonance.
            let spacing: Double
            if let step {
                spacing = 0.6 / step
            } else if struck {
                spacing = item.frequency < 95 ? 45 : min(200, max(32, (item.frequency - 1_200) * 0.04))
            } else {
                spacing = item.frequency < 80 ? 55 : 22
            }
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
        return (result, step)
    }

    /// A high partial can change phase very quickly just after a strike.
    /// Follow that transition in fine steps before widening the intervals
    /// as it rings out. Keep several cycles per fit where practical, and
    /// use slower envelopes for low resonances whose beats can last seconds.
    func knots(frequency hz: Double, struck: Bool, regularStep: Double?) -> [Int] {
        if !struck {
            let interval = hz < 90 ? 0.012 : 0.016
            let count = max(1, min(800, Int(Double(release - onset) / (rate * interval))))
            var frames = (0...count).map { j in
                onset + Int((Double(j) * Double(release - onset) / Double(count)).rounded())
            }
            frames = (frames + zip(frames, frames.dropFirst()).compactMap { x, y in
                x - onset < Int(rate * 0.16) ? (x + y) / 2 : nil
            }).sorted()
            return frames
        }
        var frames = [onset]
        while let frame = frames.last, frame < release {
            let t = Double(frame - onset) / rate
            let step: Double
            if let regularStep {
                step = max(regularStep, min(0.012, 0.6 / hz))
            } else if hz > 1_200 {
                let interval: Double = switch t {
                case ..<0.018: 0.00035
                case ..<0.16: 0.001
                case ..<0.36: 0.002
                case ..<0.9: 0.004
                default: 0.012
                }
                step = max(interval, 1.6 / hz)
            } else if hz < 350 {
                step = hz < 95 ? 0.010 : 0.016
            } else {
                let sustain = max(0.016, Double(signal.count) / rate / 150)
                step = t < 0.12 ? 0.007 : min(sustain, t < 0.5 ? 0.019 : 0.034)
            }
            // Cap the number of knots even at the lowest input rate.
            let interval = t < 1 ? step : max(step, Double(release - onset) / (rate * 2_048))
            let grid = interval < 0.002 ? 100_000.0 : 1_000.0
            let time = ((Double(frame) / rate + interval) * grid).rounded() / grid
            let next = max(frame + 1, Int((time * rate).rounded()))
            frames.append(next + (next - frame) / 2 > release ? release : next)
        }
        return frames
    }

    /// Remove the least consequential knots first. Omitting the center
    /// point replaces two ramps with one. The squared difference integrates
    /// to width * height² / 3, so both duration and level affect the cost.
    private func sparseCurve(_ curve: [TracePoint]) -> [TracePoint] {
        let tolerance = detail == .compact ? 0.000056 : 0.00004
        var kept = curve
        for scale in [0.01, 0.04, 0.16, 0.5, 1] {
            var next = [kept[0]]
            for i in 1..<(kept.count - 1) {
                let a = next[next.count - 1], b = kept[i], c = kept[i + 1]
                let width = Double(c.frame - a.frame)
                let t = Double(b.frame - a.frame) / width
                let error = b.value - (a.value + (c.value - a.value) * t)
                if width * error * error > 3 * energy * tolerance * scale { next.append(b) }
            }
            next.append(kept[kept.count - 1])
            kept = next
        }
        return kept
    }

    mutating func fit(_ frequencies: [Double], into sound: inout SpectralSound,
                      struck: Bool, step: Double?) throws {
        let first = sound.partials.count
        // Reserve 448 noise controls and up to 36 three-point attacks.
        var budget = struck ? SpectralSound.pointLimit / sound.channels - 600 : 1_840
        for (index, hz) in frequencies.enumerated() {
            try Task.checkCancellation()
            let frames = knots(frequency: hz, struck: struck, regularStep: step)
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
                guard maximum > 0.000001, maximum <= 4 else { continue }
                let sparse: [TracePoint]
                if struck {
                    sparse = sparseCurve(curve)
                } else {
                    let limit = min(budget - 6 * (frequencies.count - index - 1), 660)
                    guard limit > 2 else { continue }
                    sparse = simplify(curve, tolerance: 0.035 * maximum, limit: limit)
                }
                guard sparse.count <= budget else { continue }
                let points = sparse.map {
                    SpectralSound.Point(sampleTime($0.frame, rate), ($0.value / maximum * 1_000).rounded() / 1_000)
                }
                var tone = SpectralSound.Partial(frequency: hz, gain: (maximum * 1e6).rounded() / 1e6,
                                                 phase: (phase * 10_000).rounded() / 10_000,
                                                 channel: channel, envelope: points)
                if struck { sound.refit(&tone, to: signal) }
                var benefit = 0.0
                sound.emit(tone) { j, value in benefit += value * (2 * signal[j] - value) }
                guard benefit > energy * (struck ? 0.00008 : 0.0002) else { continue }
                sound.emit(tone) { j, value in signal[j] -= value }
                budget -= points.count
                sound.partials.append(tone)
            }
        }
        guard struck else { return }
        // Neighboring resonances overlap. Refit each retained envelope
        // once with the others present, then use remaining attack slots.
        for i in first..<sound.partials.count {
            try Task.checkCancellation()
            var tone = sound.partials[i]
            sound.emit(tone) { j, value in signal[j] += value }
            sound.refit(&tone, to: signal)
            // Keep whole millisecond timestamps when they select exactly
            // the same PCM frame. Long decays then need fewer source bytes.
            for j in tone.envelope.indices {
                let time = tone.envelope[j].time
                let short = (time * 1_000).rounded() / 1_000
                if (time * rate).rounded() == (short * rate).rounded() { tone.envelope[j].time = short }
            }
            sound.emit(tone) { j, value in signal[j] -= value }
            sound.partials[i] = tone
        }
        let count = sound.partials.count - first
        // A negative balance deducts voices already spent from the
        // additional twelve that attacks may use for a concentrated hit.
        if count > 0, count < detail.voices + 12 {
            try attacks(into: &sound, available: detail.voices - count)
        }
    }
}
