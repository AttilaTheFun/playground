import Foundation

extension SpectralSound {
    /// A gentle puff before a note can disappear in a whole-recording fit.
    /// Compare the local noise floors after the tonal bank has settled.
    func addingBreath(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard noise.isEmpty, !partials.isEmpty, frames > sampleRate / 8 else { return self }
        let tonal = try render()
        var additions = [NoiseBand]()
        for channel in 0..<channels {
            let reference = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            let predicted = stride(from: channel, to: tonal.samples.count, by: channels).map {
                Double(tonal.samples[$0]) / 32_768
            }
            let analysis = SpectralChannel(reference, rate: sampleRate, channel: channel, detail: detail)
            additions += try analysis.breath(missingFrom: predicted)
        }
        guard !additions.isEmpty else { return self }
        let base = try ReconstructionScore(original: input, reproduction: tonal)
        guard base.match > 0.99 else { return self }
        var trial = self
        trial.noise = additions
        let stereo = trial.airCorrelation(input, tonal)
        trial.noiseCorrelation = stereo
        do {
            let maximum = detail == .compact ? min(96 * 1_024, max(4_096, frames * channels / 5)) : 131_072
            let source = MediaDocument.audio(AudioRecipe(source: .synthesized(trial)))
            let bytes = try source.swiftSource().utf8.count
            if bytes > maximum {
                guard detail == .compact else { return self }
                let cost = trial.literal().utf8.count - literal().utf8.count
                guard let smaller = try reservingBytes(cost, input: input) else { return self }
                trial = smaller
                trial.noise = additions
                trial.noiseCorrelation = stereo
            }
            let score = try ReconstructionScore(original: input, reproduction: trial.render())
            // A different realization of breath costs some sample accuracy.
            // Bound that tradeoff and reject any new sustained noise.
            let tolerance = min(0.0015, (base.match - 0.99) * 0.8)
            guard score.match >= base.match - tolerance,
                  score.addedNoise.score >= min(0.9999, base.addedNoise.score) - 0.00003 else { return self }
            return trial
        } catch MediaFailure.limit {
            return self
        }
    }

    /// Compare the high frequencies of the missing sound. Differencing
    /// twice suppresses the fundamental, which may be centered over
    /// unrelated left and right air. Preserve mono and inverted channels.
    private func airCorrelation(_ input: PCMBuffer, _ tonal: PCMBuffer) -> Double {
        guard channels == 2 else { return 0 }
        let rate = Double(sampleRate)
        let start = noise.compactMap { $0.envelope.first?.time }.min() ?? 0
        let end = noise.compactMap { $0.envelope.last?.time }.max() ?? 0
        let lo = Int((start * rate).rounded()), hi = min(frames, Int((end * rate).rounded()))
        guard hi > lo + 2 else { return 0 }
        func difference(_ k: Int) -> Double {
            Double(input.samples[k]) - Double(tonal.samples[k])
        }
        var ll = 0.0, lr = 0.0, rr = 0.0
        for i in (lo + 2)..<hi {
            let k = i * 2
            let x = difference(k) - 2 * difference(k - 2) + difference(k - 4)
            let y = difference(k + 1) - 2 * difference(k - 1) + difference(k - 3)
            ll += x * x
            lr += x * y
            rr += y * y
        }
        guard ll > 0, rr > 0 else { return 0 }
        let value = lr / sqrt(ll * rr)
        return abs(value) < 0.05 ? 0 : (value * 1_000).rounded() / 1_000
    }
}

private extension SpectralChannel {
    func breath(missingFrom predicted: [Double]) throws -> [SpectralSound.NoiseBand] {
        guard peak > 0.001, let start = signal.firstIndex(where: { abs($0) >= peak * 0.005 }) else { return [] }
        let first = max(onset, start - 2 * hop)
        var last = min(release, first + Int(rate * 0.3))
        // Never bridge a hard cut to another event. Taper away smoothly
        // after the attack, leaving the existing decay untouched.
        var quiet = 0
        guard last > start else { return [] }
        for frame in start...last {
            quiet = signal[frame] == 0 ? quiet + 1 : 0
            if quiet >= hop { last = frame - quiet + 1; break }
        }
        guard last > first + size else { return [] }
        let compact = detail == .compact
        let cuts = [1_400.0, 2_900, 5_600]
        let edges = cuts.filter { $0 + 500 < rate / 2 } + [min(12_200, rate * 0.5)]
        let bins = edges.map { Int(($0 * Double(size) / rate).rounded()) }
        let ranges = zip(bins, bins.dropFirst()).map { $0..<$1 }
        var spectrum = SpectralWindow(size: size, padding: 1)
        let frames = sampleFrames(first: first, last: last, step: hop)
        var trace = Array(repeating: [Double](), count: ranges.count)
        for frame in frames {
            try Task.checkCancellation()
            func measure(_ samples: [Double]) -> [Double] {
                spectrum.measure(samples, at: frame)
                return ranges.map { band in
                    let powers = band.map { spectrum.energy($0..<($0 + 1)) }.sorted()
                    // The weakest half of a diffuse spectrum contains about
                    // 15% of its energy. Match only what the tones omitted.
                    return min(spectrum.energy(band), 6.5 * powers.prefix(powers.count / 2).reduce(0, +))
                }
            }
            let goal = measure(signal), existing = measure(predicted)
            for i in trace.indices {
                // Allow for slight changes in harmonics between FFT bins.
                let missing = max(0, goal[i] - 1.3 * existing[i])
                trace[i].append(missing)
            }
        }

        var result = [SpectralSound.NoiseBand]()
        // Ignore quantization and weak fitting errors below -85 dBFS or
        // 59 dB below this channel's peak, whichever is louder.
        let floor = max(3e-9, peak * peak * 1.3e-6)
        for (i, powers) in trace.enumerated() {
            guard powers.filter({ $0 > floor }).count >= 3 else { continue }
            var levels = [TracePoint]()
            let end = powers.lastIndex(where: { $0 > floor * 0.4 }) ?? 0
            let stop = min(powers.count - 1, end + 2)
            for j in 0...stop {
                let smooth = (powers[max(0, j - 1)] + 2 * powers[j] + powers[min(j + 1, stop)]) / 4
                let time = Double(frames[j] - first) / rate
                let taper = min(1.0, max(0.0, (0.3 - time) / 0.16))
                let silent = j == stop || (j == 0 && first > 0)
                let value = silent ? 0 : taper * sqrt(0.78 * max(0, smooth - floor * 0.35))
                levels.append(TracePoint(frames[j], value))
            }
            guard let curve = envelope(levels, tolerance: 0.125, limit: compact ? 5 : 16) else { continue }
            var envelope = curve.points
            if compact {
                for k in 1..<(envelope.count - 1) {
                    let frame = envelope[k]
                    let time = (frame.time * 1_000).rounded() / 1_000
                    if time > envelope[k - 1].time + 1 / rate && time < envelope[k + 1].time - 1 / rate {
                        envelope[k].time = time
                    }
                    envelope[k].value = (frame.value * 100).rounded() / 100
                }
            }
            result.append(.init(low: edges[i], high: edges[i + 1], gain: curve.gain,
                                channel: channel, envelope: envelope))
        }
        return result
    }
}
