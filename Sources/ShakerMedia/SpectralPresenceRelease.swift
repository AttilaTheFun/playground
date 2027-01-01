import Foundation

extension SpectralSound {
    /// Long pitch tracks can stop before a quiet, still pitched release.
    /// Measure the residual on that channel and continue the existing voice
    /// only when its phase explains the fade. Never add a voice or noise.
    func extendingRelease(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard frames > sampleRate / 3, frames <= sampleRate * 3 else { return self }
        let eligible = partials.indices.filter { i in
            let tone = partials[i]
            guard tone.wave == .sine, tone.gain > 0, tone.envelope.count >= 5,
                  tone.frequency > 120, tone.frequency < 1_200,
                  let first = tone.envelope.first, let last = tone.envelope.last else { return false }
            return last.time > 0.25 && last.time - first.time > 0.1 && last.time + 0.066 < duration
        }
        guard !eligible.isEmpty else { return self }
        let compact = detail == .compact
        var trial = compact ? shorterPitch() : self
        let predicted = try trial.render()
        var changed = false
        for channel in 0..<channels {
            let samples = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            guard let end = samples.lastIndex(where: { $0 != 0 }) else { continue }
            let total = samples.reduce(0.0) { $0 + $1 * $1 }
            var remaining = samples
            for i in remaining.indices {
                remaining[i] -= Double(predicted.samples[i * channels + channel]) / 32_768
            }
            for i in eligible.filter({ partials[$0].channel == channel }).prefix(8) {
                try Task.checkCancellation()
                if let voice = release(trial.partials[i], target: &remaining, energy: total, end: end) {
                    trial.partials[i] = voice
                    changed = true
                }
            }
        }
        guard changed, (try? trial.validate()) != nil else { return self }
        let cap = compact ? min(96 * 1_024, max(4_096, input.samples.count / 5)) : 131_072
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(trial)))
        guard try document.swiftSource().utf8.count <= cap else { return self }
        let prior = compact ? try render() : predicted
        let next = try trial.render()
        guard try next.preservesLevel(of: input, prior: prior) else { return self }
        let before = try ReconstructionScore(original: input, reproduction: prior)
        let after = try ReconstructionScore(original: input, reproduction: next)
        guard after.errorEnergy < before.errorEnergy, after.match >= before.match,
              after.addedNoise.score >= before.addedNoise.score else { return self }
        return trial
    }

    private func release(_ tone: Partial, target: inout [Double], energy: Double, end: Int) -> Partial? {
        guard let last = tone.envelope.last else { return nil }
        let rate = Double(sampleRate)
        let finish = Int((last.time * rate).rounded())
        let count = min(6, Int(Double(end - finish) / rate / 0.024))
        guard count >= 2 else { return nil }
        // Allow a short transition back towards the carrier pitch. Fit up
        // to six new levels including a final zero strictly before the last
        // recorded sample. Preserve every level preceding the old endpoint.
        var trial = tone
        let time = (last.time * 1_000).rounded()
        func timeForPoint(_ k: Int) -> Double { (time + Double(8 + k * 24)) / 1_000 }
        for k in 0..<count {
            trial.envelope.append(Point(timeForPoint(k), 0))
        }
        if let r = tone.pitch.last, abs(r.value - 1) < 0.1, r.time <= last.time {
            if (r.time * rate).rounded() < Double(finish) {
                trial.pitch.append(Point(last.time, r.value))
            }
            trial.pitch.append(Point(last.time + 0.012, 1))
        }
        emit(tone) { j, x in target[j] += x }
        refit(&trial, to: target)
        emit(tone) { j, x in target[j] -= x }
        let scale = trial.gain / tone.gain
        var levels = tone.envelope
        let start = levels.count - 1
        for k in 0...count {
            let value = (trial.envelope[start + k].value * scale * 100_000).rounded() / 100_000
            guard abs(value) <= 1 else { return nil }
            if k == 0 {
                levels[start].value = value
            } else {
                levels.append(Point(timeForPoint(k - 1), value))
            }
        }
        while levels.count > start + 2, abs(levels[levels.count - 2].value * tone.gain) < 4.0 / 32_768 {
            levels.removeLast()
        }
        guard levels.count > start + 2 else { return nil }
        levels[levels.count - 1].value = 0
        trial.gain = tone.gain
        trial.envelope = levels
        var power = 0.0, saved = 0.0
        emit(trial) { j, x in
            if j > finish {
                power += x * x
                saved += x * (2 * target[j] - x)
            }
        }
        guard saved > max(power * 0.5, energy * 0.000007) else { return nil }
        emit(tone) { j, x in target[j] += x }
        emit(trial) { j, x in target[j] -= x }
        return trial
    }

    /// In Compact, save a few digits on bends while carrying the phase
    /// error into the next ratio. Round times only on the same PCM frame.
    private func shorterPitch() -> Self {
        var next = self
        let rate = Double(sampleRate)
        func shorten(_ t: Double) -> Double {
            let value = (t * 10_000).rounded() / 10_000
            return value <= duration && (value * rate).rounded() == (t * rate).rounded() ? value : t
        }
        for i in partials.indices {
            var tone = partials[i]
            guard let a = tone.envelope.first, let b = tone.envelope.last, tone.envelope.count > 3 else { continue }
            for k in tone.envelope.indices { tone.envelope[k].time = shorten(tone.envelope[k].time) }
            var error = 0.0
            let count = tone.pitch.count
            for k in tone.pitch.indices {
                let left = ((k == 0 ? a.time : tone.pitch[k - 1].time) * rate).rounded()
                let right = ((k + 1 == count ? b.time : tone.pitch[k + 1].time) * rate).rounded()
                let t = (tone.pitch[k].time * rate).rounded()
                let span = (t - left) * (k == 0 ? 1 : 0.5) + (right - t) * (k + 1 == count ? 1 : 0.5)
                guard span > 0 else { continue }
                let original = tone.pitch[k].value
                let value = ((original + error / span) * 100_000).rounded() / 100_000
                guard (0.001...1_000).contains(value) else { continue }
                error += (original - value) * span
                tone.pitch[k] = Point(shorten(tone.pitch[k].time), value)
            }
            next.partials[i] = tone
        }
        return next
    }
}

private extension PCMBuffer {
    /// AddedNoise measures diffuse energy over a longer interval. Also
    /// reject a new tone in silence, or one that raises the level more
    /// than 1 dB above the recording in a 20 ms window.
    func preservesLevel(of input: Self, prior: Self) throws -> Bool {
        let hop = sampleRate / 100 * channels
        for start in stride(from: 0, to: samples.count, by: hop) {
            try Task.checkCancellation()
            var reference: Int64 = 0, old: Int64 = 0, trial: Int64 = 0
            for i in start..<min(samples.count, start + 2 * hop) {
                let a = Int64(input.samples[i]), b = Int64(prior.samples[i]), c = Int64(samples[i])
                reference += a * a
                old += b * b
                trial += c * c
            }
            if trial > old, trial * 100 > reference * 126 { return false }
        }
        return true
    }
}
