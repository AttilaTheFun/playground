import Foundation

extension SpectralSound {
    /// A narrow upper resonance can carry very little of an impact's total
    /// energy. Look for coherent ringing in the leading eighth of a second.
    /// Keep the existing texture fit for sounds that already have noise bands.
    func restoringStrike(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard noise.isEmpty, sampleRate >= 12_000, frames >= sampleRate / 3,
              partials.count >= channels * 4 else { return self }
        let window = sampleRate / 8
        var early = 0.0, total = 0.0, following = 0.0
        for i in input.samples.indices {
            if i % 16_384 == 0 { try Task.checkCancellation() }
            let sample = Double(input.samples[i])
            total += sample * sample
            if i < window * channels { early += sample * sample }
            else if i < 2 * window * channels { following += sample * sample }
        }
        // Require a decaying attack with more than three times its share
        // of the recording's energy. Skip steady sounds and slow entrances.
        guard early > following, early * Double(frames) > 3 * total * Double(window) else { return self }
        let limit = detail == .compact ? min(96 * 1_024, max(4_096, frames * channels / 5)) : 131_072
        let capacity = (limit - (try strikeBytes())) / channels
        // Estimate one short oscillator with a three-point envelope here.
        // Check the actual complete recipe after the optional refit.
        guard capacity >= 192 else { return self }
        var result = self
        var head = self
        head.frames = window
        for channel in 0..<channels {
            try Task.checkCancellation()
            let tones = partials.filter { $0.channel == channel }
            let free = max(0, detail.voices + 12 - tones.count)
            let samples = stride(from: channel, to: window * channels, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            var residual = SpectralChannel(samples, rate: sampleRate, channel: channel, detail: detail)
            guard residual.energy > 0 else { continue }
            for tone in tones where (tone.envelope.first?.time ?? 0) < head.duration {
                head.emit(tone) { i, value in residual.signal[i] -= value }
            }
            guard let initial = residual.strikeError(samples), initial > residual.energy * 1e-6 else { continue }
            let weak = head.replaceable(tones, residual.signal)
            let slots = min(12, capacity / 192, free + min(5, weak.count))
            guard slots > 0 else { continue }
            let extra = try residual.upperRinging(head, count: slots)
            guard !extra.isEmpty else { continue }
            if extra.count > free {
                var altered = tones
                for i in weak.prefix(extra.count - free).sorted(by: >) {
                    head.emit(altered.remove(at: i)) { j, value in residual.signal[j] += value }
                }
                try head.rebalance(&altered, residual: &residual.signal)
                if let error = residual.strikeError(samples), error < initial {
                    result.partials.removeAll { $0.channel == channel }
                    result.partials += altered + extra
                    continue
                }
                // Replacing low voices was too costly. Use only spare slots.
                guard free > 0 else { continue }
                residual.signal = samples
                for tone in tones where (tone.envelope.first?.time ?? 0) < head.duration {
                    head.emit(tone) { j, value in residual.signal[j] -= value }
                }
                for tone in extra.prefix(free) {
                    head.emit(tone) { j, value in residual.signal[j] -= value }
                }
            }
            if let error = residual.strikeError(samples), error < initial {
                result.partials += extra.prefix(free)
            }
        }
        guard result != self else { return self }
        do {
            try result.validate()
            guard try result.strikeBytes() <= limit else { return self }
        } catch MediaFailure.limit { return self }
        return result
    }

    private func strikeBytes() throws -> Int {
        try MediaDocument.audio(AudioRecipe(source: .synthesized(self))).swiftSource().utf8.count
    }

    /// Rank the existing short, low attacks by the energy lost if dropped.
    private func replaceable(_ tones: [Partial], _ residual: [Double]) -> [Int] {
        var costs = [(Int, Double)]()
        for i in tones.indices {
            let tone = tones[i]
            guard tone.frequency < 2_000, tone.envelope.count == 3, tone.pitch.isEmpty,
                  let last = tone.envelope.last, (last.time * Double(sampleRate)).rounded() < Double(frames) else { continue }
            var cost = 0.0
            emit(tone) { j, x in cost += x * (2 * residual[j] + x) }
            costs.append((i, cost))
        }
        return costs.sorted { $0.1 < $1.1 }.map { $0.0 }
    }

    /// When the voice bank is full, try to carry the same low attack on fewer
    /// oscillators with more flexible envelopes. Leave all longer tones alone.
    private func rebalance(_ tones: inout [Partial], residual: inout [Double]) throws {
        for pass in 0..<4 {
            try Task.checkCancellation()
            for i in tones.indices {
                var tone = tones[i]
                guard tone.frequency < 2_000, tone.envelope.count >= 3, tone.pitch.isEmpty,
                      let last = tone.envelope.last, (last.time * Double(sampleRate)).rounded() < Double(frames) else { continue }
                if pass == 0 {
                    // Keep the original corners and aim for 750 controls
                    // per second over just the short attack.
                    var shape = [Point]()
                    for (a, b) in zip(tone.envelope, tone.envelope.dropFirst()) {
                        let count = max(1, Int(((b.time - a.time) * 750).rounded()))
                        for k in 0..<count {
                            let t = Double(k) / Double(count)
                            shape.append(Point(a.time + t * (b.time - a.time), a.value + t * (b.value - a.value)))
                        }
                    }
                    tone.envelope = shape + [last]
                }
                emit(tones[i]) { j, x in residual[j] += x }
                refit(&tone, to: residual)
                tone.envelope[0].value = tones[i].envelope[0].value
                tone.envelope[tone.envelope.count - 1].value = last.value
                tones[i] = tone
                emit(tone) { j, x in residual[j] -= x }
            }
        }
    }
}

private extension SpectralChannel {
    /// An overloaded mix changes the renderer's soft knee across the whole
    /// recording. Skip those fits to keep the tail exactly the same.
    func strikeError(_ original: [Double]) -> Double? {
        var sum = 0.0
        for i in signal.indices {
            guard abs(original[i] - signal[i]) <= 1 else { return nil }
            sum += signal[i] * signal[i]
        }
        return sum
    }

    struct StrikePeak {
        let hertz: Double
        let center: Int
        let width: Int
        let rank: Double
    }

    /// Second differences emphasize the leading edge of a strike over a
    /// much stronger low note. Fit gain, phase and timing on the actual
    /// residual. Rank fits by the same second-difference energy weighting.
    mutating func upperRinging(_ head: SpectralSound, count: Int) throws -> [SpectralSound.Partial] {
        var diff = [Double](repeating: 0, count: signal.count)
        for i in 1..<(signal.count - 1) { diff[i] = signal[i] - (signal[i - 1] + signal[i + 1]) * 0.5 }
        var peaks = [StrikePeak]()
        for n in [size / 8, size / 4, size / 2, size, size * 2] {
            try Task.checkCancellation()
            var spectrum = SpectralWindow(size: n, padding: 2)
            for j in stride(from: onset + n / 8, to: release, by: n / 4) {
                spectrum.measure(diff, at: j)
                for peak in spectrum.peaks(rate: rate, floor: 0, limit: 8) {
                    let hz = peak.frequency
                    guard peak.fraction > 0.02, hz > 2_000, hz < min(12_000, rate * 0.44) else { continue }
                    let rank = peak.amplitude * peak.amplitude * Double(n)
                    peaks.append(StrikePeak(hertz: hz, center: j, width: n, rank: rank))
                }
            }
        }
        peaks.sort { $0.rank > $1.rank }
        var tones = [SpectralSound.Partial]()
        for _ in 0..<count {
            try Task.checkCancellation()
            var best: Attack?
            var rank = 0.0
            func consider(_ center: Int, _ rise: Int, _ fall: Int, _ hz: Double) {
                let left = min(rise, center - onset), right = min(fall, release - center)
                guard left >= 16, right >= 16, hz < rate * 0.46,
                      let candidate = attack(at: center, rise: left, fall: right, hertz: hz),
                      candidate.benefit > energy * 1e-7 else { return }
                let weight = 1 - cos(2 * Double.pi * hz / rate)
                let value = weight * weight * candidate.benefit
                if value > rank { best = candidate; rank = value }
            }
            for peak in peaks.prefix(18) {
                consider(peak.center, peak.width / 2, peak.width / 2, peak.hertz)
                consider(peak.center, peak.width / 4, peak.width, peak.hertz)
            }
            for scale in [2, 4, 8, 16] {
                guard let p = best else { break }
                let width = p.rise + p.fall
                for sign in [-1, 1] {
                    let step = Double(sign) * rate / Double(width * scale)
                    consider(p.center + sign * width / (4 * scale), p.rise, p.fall, p.tone.frequency)
                    consider(p.center, p.rise, p.fall, p.tone.frequency + step)
                    consider(p.center, p.rise + sign * p.rise / scale, p.fall, p.tone.frequency)
                    consider(p.center, p.rise, p.fall + sign * p.fall / scale, p.tone.frequency)
                }
            }
            guard let chosen = best else { break }
            head.emit(chosen.tone) { j, x in signal[j] -= x }
            tones.append(chosen.tone)
            // A peak visible at several scales should not take several slots.
            peaks.removeAll { peak in
                let span = min(peak.width, chosen.last - chosen.first)
                return abs(peak.hertz - chosen.tone.frequency) * Double(span) < rate &&
                    abs(peak.center - chosen.center) * 2 <= max(peak.width, chosen.last - chosen.first)
            }
        }
        return tones
    }
}
