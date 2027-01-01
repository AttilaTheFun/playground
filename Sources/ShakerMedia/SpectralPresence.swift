import Foundation

extension SpectralSound {
    /// The main pass can miss a sustained high partial when the first few
    /// harmonics dominate the spectrum. Search the remaining signal in each
    /// channel, keeping its own phase. Never boost a band or synthesize air.
    func restoringPresence(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard frames <= sampleRate * 3, frames >= sampleRate / 5,
              partials.count >= channels * 4 else { return self }
        let limit = detail.voices + (try concentrated(input, factor: 2.5) ? 12 : 0)
        let before = try render()
        let compact = detail == .compact
        var additions = [(tone: Partial, priority: Double)]()
        for channel in 0..<channels {
            let count = partials.count { $0.channel == channel }
            var slots = min(12, limit - count)
            guard slots > 0 else { continue }
            let original = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            guard let first = original.firstIndex(where: { $0 != 0 }),
                  let last = original.lastIndex(where: { $0 != 0 }) else { continue }
            var target = original
            var total = 0.0
            for i in target.indices {
                total += target[i] * target[i]
                target[i] -= Double(before.samples[i * channels + channel]) / 32_768
            }
            let analysis = SpectralChannel(target, rate: sampleRate, channel: channel, detail: .detailed)
            guard analysis.energy > total * 0.000005 else { continue }
            // Prefer missing upper harmonics to a second fit of a loud
            // low partial. The weighting affects selection only, never gain.
            func priority(_ track: SpectralTrack) -> Double {
                let f = min(8_500, track.peaks[track.strongest].frequency)
                return track.power * f * f * f
            }
            let tracks = try analysis.tracks().sorted { priority($0) > priority($1) }
            for track in tracks {
                if slots == 0 { break }
                try Task.checkCancellation()
                let frequency = track.peaks[track.strongest].frequency
                guard track.peaks.count >= 8, frequency >= 1_500,
                      frequency < min(11_000, Double(sampleRate) * 0.46),
                      track.peaks.allSatisfy({ abs($0.frequency - frequency) < max(55, frequency * 0.02) })
                else { continue }
                let start = max(first, analysis.onset, track.first - 3 * analysis.hop)
                let end = min(last, analysis.release, track.first + (track.peaks.count + 2) * analysis.hop)
                guard end > start + analysis.hop else { continue }
                let gap = compact && fillsGap(at: frequency)
                let tone = fitPresence(track, in: target, channel: channel, hop: analysis.hop,
                                       start: start, end: end, compact: compact, gap: gap)
                // Check the actual quantized voice against both signals.
                // A correction that just cancels an existing oscillator
                // has no matching component in the original.
                var energy = 0.0, reduction = 0.0, direct = 0.0
                emit(tone) { i, x in
                    energy += x * x
                    reduction += x * (2 * target[i] - x)
                    direct += x * original[i]
                }
                guard reduction > max(total * 0.000005, energy * 0.6), direct > energy * 0.7 else { continue }
                func nearby(_ voice: Partial) -> Bool {
                    voice.channel == channel && abs(voice.frequency - frequency) < max(55, frequency * 0.015)
                }
                let covered = partials.contains(where: nearby) || additions.contains { nearby($0.tone) }
                let weight = covered ? 0.35 : (gap ? 3.0 : 1)
                let gain = reduction * frequency * frequency * frequency * weight
                additions.append((tone, gain))
                slots -= 1
                emit(tone) { i, x in target[i] -= x }
            }
        }
        guard !additions.isEmpty else { return self }
        // Allow roughly one in four interior level knots (about 18 bytes each).
        // A short patch with few controls cannot afford to lose many.
        let nodes = partials.reduce(0) { $0 + max(0, $1.envelope.count - 2) }
        let cap = compact ? min(96 * 1_024, max(4_096, input.samples.count / 5)) : 131_072
        let headroom = cap - (try MediaDocument.audio(AudioRecipe(source: .synthesized(self))).swiftSource().utf8.count)
        let allowance = compact ? max(headroom, min(18 * nodes / 4, 2_400)) : headroom
        var single = self
        single.partials = []
        single.noise = []
        let header = single.literal().utf8.count + "\n            ".utf8.count
        var cost = 0, added = [Partial]()
        for item in additions.sorted(by: { $0.priority > $1.priority }) {
            single.partials = [item.tone]
            let bytes = single.literal().utf8.count - header
            if cost + bytes <= allowance {
                cost += bytes
                added.append(item.tone)
            }
        }
        guard !added.isEmpty, var next = try compact ? reservingBytes(cost, input: input) : self else {
            return self
        }
        next.partials += added
        guard (try? next.validate()) != nil else { return self }
        let score = try ReconstructionScore(original: input, reproduction: before)
        let after = try ReconstructionScore(original: input, reproduction: next.render())
        guard after.errorEnergy < score.errorEnergy, after.match >= score.match,
              after.addedNoise.score >= score.addedNoise.score - 0.0005 else { return self }
        return next
    }

    // Look for a single hole between measured harmonics. Require at
    // least three lower harmonics and one above, in every channel.
    // Both the carrier and its level must still fit the recording.
    private func fillsGap(at frequency: Double) -> Bool {
        guard !partials.contains(where: { abs($0.frequency - frequency) < max(55, frequency * 0.015) }) else {
            return false
        }
        return (4...16).contains { n in
            let step = frequency / Double(n)
            return (0..<channels).allSatisfy { channel in
                (1...(n + 1)).allSatisfy { i in
                    i == n || partials.contains {
                        $0.channel == channel && abs(Double(i) * step - $0.frequency) < step * 0.1
                    }
                }
            }
        }
    }

    private func fitPresence(_ track: SpectralTrack, in target: [Double], channel: Int,
                             hop: Int, start: Int, end: Int, compact: Bool, gap: Bool) -> Partial {
        let rate = Double(sampleRate)
        let nodes = compact ? 5 : min(17, track.peaks.count)
        var tone = compact
            ? track.carrier(gap: gap, rate: rate, hop: hop, start: start, end: end, channel: channel)
            : track.oscillator(rate: rate, hop: hop, start: start, end: end, channel: channel, limit: nodes)
        tone.envelope = (0..<nodes).map { i in
            Point(sampleTime(start + (end - start) * i / (nodes - 1), rate), 0)
        }
        refit(&tone, to: target)
        if compact {
            placeKnots(&tone, in: target)
            refit(&tone, to: target)
            for k in tone.envelope.indices {
                tone.envelope[k].value = (tone.envelope[k].value * 100).rounded() / 100
            }
        } else {
            for _ in 0..<2 {
                alignPitch(&tone, with: target)
                refit(&tone, to: target)
            }
        }
        tone.envelope[0].value = 0
        tone.envelope[nodes - 1].value = 0
        return tone
    }
}

private extension SpectralTrack {
    func carrier(gap: Bool, rate: Double, hop: Int, start: Int, end: Int, channel: Int) -> SpectralSound.Partial {
        let dt = Double(hop) / rate
        let duration = Double(end - start) / rate
        // In a weak interior harmonic the loudest frame can be biased
        // toward a neighboring tone. Center the search on the full track.
        let center = gap
            ? peaks.reduce(0.0) { $0 + $1.frequency * $1.amplitude * $1.amplitude } / power
            : peaks[strongest].frequency
        // Pick the sine that best explains the tracked phase, modulo half a
        // period because a signed envelope can also reverse polarity.
        var best = -1.0, phase = 0.0, frequency = center
        for index in -12...12 {
            let hz = ((center + Double(index) / (8 * duration)) * 100).rounded() / 100
            var a = 0.0, b = 0.0
            for (i, peak) in peaks.enumerated() {
                let cycles = peak.cycles - hz * Double(i) * dt
                let scale = peak.amplitude * peak.amplitude
                a += scale * cos(4 * Double.pi * cycles)
                b += scale * sin(4 * Double.pi * cycles)
            }
            let fit = a * a + b * b
            if fit > best {
                best = fit
                frequency = hz
                let elapsed = Double(first - start) / rate
                phase = (0.5 * atan2(b, a) - elapsed * 2 * .pi * hz).remainder(dividingBy: .pi)
            }
        }
        return .init(frequency: frequency, gain: 1, phase: (phase * 100).rounded() / 100, channel: channel)
    }
}
