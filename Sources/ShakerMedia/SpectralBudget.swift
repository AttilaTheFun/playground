import Foundation

extension SpectralSound {
    /// Budget against the actual UTF-8 spelling of an editable Swift file.
    /// A fixed minimum covers imports and the controls for very short hits.
    func compacted(maximum: Int = 48 * 1_024) throws -> Self {
        let compactLimit = min(maximum, max(4_096, frames * channels / 5))
        let bytes = try MediaDocument.audio(AudioRecipe(source: .synthesized(self))).swiftSource().utf8.count
        guard bytes > compactLimit else { return self }
        var result = self
        result.partials = []
        result.noise = []
        // One extra newline and twelve spaces for each nonempty list.
        let margin = "\n            ".utf8.count
        let empty = result.literal().utf8.count
        let header = bytes - literal().utf8.count + empty + 2 * margin
        let rate = Double(sampleRate)
        var banks = [[BudgetChoice]]()

        for input in partials {
            try Task.checkCancellation()
            var tone = input
            func quantized(_ points: [Point], precision: Double) -> [Point] {
                points.map { point in
                    let frame = (point.time * rate).rounded()
                    let time = (frame * 100_000 / rate).rounded() / 100_000
                    return Point(time, (point.value * precision).rounded() / precision)
                }
            }
            tone.envelope = quantized(tone.envelope, precision: 1_000)
            tone.pitch = quantized(tone.pitch, precision: 10_000_000)
            let weight = 0.5 * tone.gain * tone.gain
            let variants = try BudgetChoice.curves(tone.envelope, rate: rate)
            banks.append(variants.map { curve, area in
                var item = tone
                item.envelope = curve
                var solo = result
                solo.partials = [item]
                let cost = solo.literal().utf8.count - empty - margin
                return BudgetChoice(size: cost, benefit: area * weight, tone: item)
            })
        }
        for band in noise {
            try Task.checkCancellation()
            let weight = band.gain * band.gain
            let variants = try BudgetChoice.curves(band.envelope, rate: rate)
            banks.append(variants.map { curve, area in
                var item = band
                item.envelope = curve
                var solo = result
                solo.noise = [item]
                let cost = solo.literal().utf8.count - empty - margin
                return BudgetChoice(size: cost, benefit: area * weight, band: item)
            })
        }
        for choice in BudgetChoice.select(banks, budget: compactLimit - header) {
            if let tone = choice.tone { result.partials.append(tone) }
            if let band = choice.band { result.noise.append(band) }
        }
        if result.noise.isEmpty { result.noiseCorrelation = 0 }
        guard !result.partials.isEmpty || !result.noise.isEmpty else { return self }
        try result.validate()
        return result
    }
}

/// Select the next curve that saves the most integrated squared error per
/// additional Swift byte. The chosen controls still refer to time in seconds.
private struct BudgetChoice {
    var size: Int
    var benefit: Double
    var tone: SpectralSound.Partial?
    var band: SpectralSound.NoiseBand?

    static func select(_ banks: [[Self]], budget: Int) -> [Self] {
        var chosen = [Self?](repeating: nil, count: banks.count)
        var remaining = budget
        while remaining > 0 {
            var best = 0.0, index = -1
            var picked: Self?
            for i in banks.indices {
                let previous = chosen[i]
                for candidate in banks[i] {
                    let cost = candidate.size - (previous?.size ?? 0)
                    guard cost <= remaining else { continue }
                    let value = candidate.benefit - (previous?.benefit ?? 0)
                    let ratio = value / Double(max(cost, 1))
                    if ratio > best { best = ratio; index = i; picked = candidate }
                }
            }
            guard let picked else { break }
            remaining -= picked.size - (chosen[index]?.size ?? 0)
            chosen[index] = picked
        }
        return chosen.compactMap { $0 }
    }

    typealias Point = SpectralSound.Point
    static func curves(_ points: [Point], rate: Double) throws -> [([Point], Double)] {
        guard points.count >= 2 else { return [(points, 1)] }
        let samples = points.map { TracePoint(Int(($0.time * rate).rounded()), $0.value) }
        var output = [([Point], Double)]()
        var count = 3
        while count < samples.count {
            try Task.checkCancellation()
            let kept = simplify(samples, tolerance: 0, limit: count)
            let area = saving(samples, kept)
            if area > 0 {
                let curve = kept.map { Point(sampleTime($0.frame, rate), $0.value) }
                output.append((curve, area))
            }
            count = count < 18 ? count + 1 : (count * 3 + 1) / 2
        }
        output.append((points, saving(samples, samples)))
        return output
    }

    /// Integrate x² − (x − y)² analytically. y is a linear interpolant
    /// through a subset of x's knots, so no extra PCM renders are needed.
    static func saving(_ samples: [TracePoint], _ kept: [TracePoint]) -> Double {
        var area = 0.0
        var j = 1
        var prior = 0.0
        for i in 1..<samples.count {
            let a = samples[i - 1], b = samples[i]
            while kept[j].frame < b.frame { j += 1 }
            let l = kept[j - 1], r = kept[j]
            let t = Double(b.frame - l.frame) / Double(r.frame - l.frame)
            let error = b.value - (l.value + (r.value - l.value) * t)
            let power = a.value * a.value + a.value * b.value + b.value * b.value
            let loss = prior * prior + prior * error + error * error
            area += Double(b.frame - a.frame) * (power - loss) / 3
            prior = error
        }
        return area
    }
}
