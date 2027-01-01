import Foundation

extension SpectralSound {
    /// A fixed carrier can follow a short bend through its envelope. A
    /// sparse fit sometimes smooths out that motion, especially near the
    /// crest of a brass or string attack. Revisit only short, concentrated
    /// sounds where the current set of voices still leaves appreciable error.
    func refiningModulation(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard detail != .detailed, frames >= sampleRate / 3, frames <= sampleRate * 3 else { return self }
        let eligible = partials.indices.filter { i in
            let tone = partials[i]
            return tone.wave == .sine && tone.pitch.isEmpty && tone.frequency >= 80 && tone.envelope.count > 2
        }
        guard eligible.count >= channels * 4, eligible.count * 2 >= partials.count,
              try concentrated(input, factor: 2.5) else { return self }
        let prior = try render()
        let before = try SpectralComparison(original: input, reproduction: prior)
        guard Double(before.waveform.errorEnergy) > 0.007 * Double(before.waveform.originalEnergy) else { return self }
        let compact = detail == .compact, rate = Double(sampleRate)
        var next = self
        for channel in 0..<channels {
            let indices = eligible.filter { partials[$0].channel == channel }
            guard !indices.isEmpty else { continue }
            var residue = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            let energy = residue.reduce(0.0) { $0 + $1 * $1 }
            // Keep every other voice, including the same realization of
            // the noise bands, in the mix when adjusting each carrier.
            for tone in partials where tone.channel == channel {
                try Task.checkCancellation()
                emit(tone) { j, x in residue[j] -= x }
            }
            for (i, band) in noise.enumerated() where band.channel == channel {
                try Task.checkCancellation()
                emit(band, index: i) { j, x in residue[j] -= x * noiseGain }
            }
            // Bound the search before repricing or serializing. Compact can
            // trade away a few existing controls to stay under its byte cap.
            let splits = try strongestSplits(indices, residue, energy: energy, limit: compact ? 32 : 384)
            guard !splits.isEmpty else { continue }
            for pass in 0..<2 {
                for i in indices {
                    try Task.checkCancellation()
                    let old = next.partials[i]
                    var tone = old
                    if pass == 0 {
                        for split in splits where split.voice == i {
                            tone.envelope.insert(split.point, at: split.index)
                        }
                    }
                    var saving = 0.0
                    emit(old) { j, x in
                        residue[j] += x
                        saving += x * (2 * residue[j] - x)
                    }
                    placeKnots(&tone, in: residue)
                    refit(&tone, to: residue)
                    for k in tone.envelope.indices {
                        let time = tone.envelope[k].time
                        let ms = (time * 1_000).rounded() / 1_000
                        if (ms * rate).rounded() == (time * rate).rounded() { tone.envelope[k].time = ms }
                        if compact { tone.envelope[k].value = (tone.envelope[k].value * 100).rounded() / 100 }
                    }
                    if old.envelope.first?.value == 0 { tone.envelope[0].value = 0 }
                    if old.envelope.last?.value == 0 { tone.envelope[tone.envelope.count - 1].value = 0 }
                    var trial = 0.0
                    emit(tone) { j, x in trial += x * (2 * residue[j] - x) }
                    if trial > saving { next.partials[i] = tone }
                    emit(next.partials[i]) { j, x in residue[j] -= x }
                }
            }
        }
        guard next != self, (try? next.validate()) != nil else { return self }
        do {
            if compact {
                guard let limited = try next.reservingBytes(0, input: input) else { return self }
                next = limited
            }
            let source = try MediaDocument.audio(AudioRecipe(source: .synthesized(next))).swiftSource()
            let limit = compact ? min(96 * 1_024, max(4_096, input.samples.count / 5)) : 131_072
            guard source.utf8.count <= limit else { return self }
        } catch MediaFailure.limit { return self }

        let output = try next.render()
        guard try output.preservesLevel(of: input, prior: prior) else { return self }
        let after = try SpectralComparison(original: input, reproduction: output)
        // Require a better match and no increase in band error. Keep the
        // noise score at least as high down to a residual power of one ppm.
        guard after.waveform.match > before.waveform.match, after.bandDifference <= before.bandDifference,
              after.waveform.addedNoise.score >= min(0.999999, before.waveform.addedNoise.score) else { return self }
        return next
    }

    private struct Split {
        let voice, index: Int
        let point: Point
        let saving: Double
    }

    /// Splitting a linear ramp adds just one triangle times its carrier.
    /// Project the remaining waveform onto that triangle. Its squared
    /// projection ranks all voices on the same energy scale. The subsequent
    /// fit can move the new knot away from this initial midpoint.
    private func strongestSplits(_ indices: [Int], _ residue: [Double], energy: Double, limit: Int) throws -> [Split] {
        let rate = Double(sampleRate)
        var choices = [Split]()
        for i in indices {
            try Task.checkCancellation()
            let tone = partials[i], points = tone.envelope
            let times = points.map { Int(($0.time * rate).rounded()) }
            let last = points.count - 1
            var basis = [Double](repeating: 0, count: times[last] - times[0] + 1)
            var carrier = tone
            carrier.envelope = [Point(points[0].time, 1), Point(points[last].time, 1)]
            emit(carrier) { j, value in basis[j - times[0]] = value }
            for k in 1...last {
                let l = times[k - 1], r = times[k]
                guard r - l > sampleRate / 250 else { continue }
                let time = (Double((l + r) / 2) * 1_000 / rate).rounded() / 1_000
                let mid = Int((time * rate).rounded())
                guard l < mid, mid < r else { continue }
                var dot = 0.0, power = 0.0
                for j in (l + 1)..<r {
                    let t = j < mid ? Double(j - l) / Double(mid - l) : Double(r - j) / Double(r - mid)
                    let v = basis[j - times[0]] * t
                    dot += residue[j] * v
                    power += v * v
                }
                guard power > 1e-12, dot * dot / power > energy * 1e-8 else { continue }
                let a = points[k - 1].value, b = points[k].value
                let level = a + (b - a) / Double(r - l) * Double(mid - l) + dot / power
                guard abs(level) <= 1 else { continue }
                choices.append(Split(voice: i, index: k, point: Point(time, level), saving: dot * dot / power))
            }
        }
        return choices.sorted { $0.saving > $1.saving }.prefix(limit).sorted { $0.index > $1.index }
    }
}
