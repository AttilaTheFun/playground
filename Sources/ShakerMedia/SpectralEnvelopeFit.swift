import Foundation

/// On a short recording an entire second quadrature voice can cost more
/// than the useful part of its envelope. Compare the cost of retaining
/// each possible ramp, including the option of trimming either quiet end.
private struct EnvelopeFit {
    typealias Partial = SpectralSound.Partial
    let tone: Partial
    let bytes: [Int]
    let energy: [Double]
    let loss: [Double]

    init(_ partial: Partial) throws {
        var partial = partial
        for i in partial.envelope.indices {
            partial.envelope[i].value = (partial.envelope[i].value * 100).rounded() / 100
        }
        tone = partial
        let points = partial.envelope, n = points.count
        // Five bytes per point for the indentation shared by each row.
        bytes = points.map { "\($0.time): \($0.value), ".utf8.count + 5 }
        let weight = partial.gain * partial.gain / 6
        var prefix = [0.0]
        for i in 1..<n {
            let a = points[i - 1], b = points[i]
            let square = a.value * a.value + a.value * b.value + b.value * b.value
            prefix.append(prefix[i - 1] + weight * (b.time - a.time) * square)
        }
        energy = prefix

        // Integrate (height - slope * time)² from each possible start
        // using local coordinates. The running moments make the whole
        // table quadratic. The first factor of 1/2 is sine mean power.
        var costs = Array(repeating: 0.0, count: n * n)
        for i in 0..<(n - 1) {
            if i.isMultiple(of: 32) { try Task.checkCancellation() }
            var xx = 0.0, xy = 0.0, yy = 0.0
            var a = 0.0, b = 0.0
            for j in (i + 1)..<n {
                let x = points[j].time - points[i].time, y = points[j].value - points[i].value
                let step = x - a, slope = y / x
                xx += step * (a * a + a * x + x * x)
                yy += step * (b * b + b * y + y * y)
                xy += step * ((2 * a + x) * b + (a + 2 * x) * y)
                costs[j * n + i] = weight * max(0, yy + slope * (slope * xx - xy))
                a = x
                b = y
            }
        }
        loss = costs
    }

    /// Find a least-cost path of line segments for this price per byte.
    /// Starting later or ending earlier costs the omitted part's energy.
    func selecting(price: Double, rate: Double) -> Partial? {
        let n = bytes.count, total = energy[n - 1]
        var cost = Array(repeating: 0.0, count: n)
        var prior = Array(0..<n)
        var last = 0, best = total
        for j in 0..<n {
            // Estimate the oscillator and envelope declarations once per
            // active tone. The final selection measures actual Swift UTF-8.
            cost[j] = energy[j] + price * Double(185 + bytes[j])
            for i in 0..<j {
                let next = cost[i] + loss[j * n + i] + price * Double(bytes[j])
                if next < cost[j] {
                    cost[j] = next
                    prior[j] = i
                }
            }
            let value = cost[j] + (total - energy[j])
            if prior[j] != j && value < best {
                last = j
                best = value
            }
        }
        guard last > 0 else { return nil }
        var selected = [tone.envelope[last]]
        while prior[last] != last {
            last = prior[last]
            selected.append(tone.envelope[last])
        }
        var result = tone
        result.envelope = selected.reversed()
        // Oscillator phase starts at the first active frame. A trim must
        // advance it by exactly the elapsed frames, even on an odd rate.
        let offset = (tone.envelope[last].time * rate).rounded() - (tone.envelope[0].time * rate).rounded()
        let phase = tone.phase + 2 * Double.pi * tone.frequency * offset / rate
        result.phase = (phase.truncatingRemainder(dividingBy: 2 * .pi) * 100).rounded() / 100
        return result
    }
}

extension SpectralSound {
    /// For short, fixed-frequency resonances only. Limit the extra search
    /// independently of the input size, then enforce the usual byte cap.
    func fittingEnvelopes(_ input: PCMBuffer) throws -> Self? {
        let budget = min(96 * 1_024, max(4_096, frames * channels / 5))
        var table = [EnvelopeFit](), slots = 300_000
        for tone in partials {
            let n = tone.envelope.count
            guard tone.pitch.isEmpty, n >= 2, n <= 384, n * n <= slots else { return nil }
            slots -= n * n
            table.append(try EnvelopeFit(tone))
        }
        func bytes(_ sound: Self) throws -> Int {
            try MediaDocument.audio(AudioRecipe(source: .synthesized(sound))).swiftSource().utf8.count
        }
        var low = 0.0, high = (table.compactMap { $0.energy.last }.max() ?? 0) / 100
        var result: Self?
        for _ in 0..<24 {
            try Task.checkCancellation()
            let price = (low + high) / 2
            var next = self
            next.partials = table.compactMap { $0.selecting(price: price, rate: Double(sampleRate)) }
            if next.partials.isEmpty {
                high = price
            } else if try bytes(next) <= budget - budget / 1_000 {
                high = price
                result = next
            } else {
                low = price
            }
        }
        guard var chosen = result else { return nil }
        // With the new support and ramp locations fixed, solve again
        // against the input, accounting for all the overlapping voices.
        for channel in 0..<channels {
            let indices = chosen.partials.indices.filter { chosen.partials[$0].channel == channel }
            var residue = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            for i in indices { emit(chosen.partials[i]) { j, x in residue[j] -= x } }
            for _ in 0..<2 {
                for i in indices {
                    try Task.checkCancellation()
                    var tone = chosen.partials[i]
                    emit(tone) { j, x in residue[j] += x }
                    refit(&tone, to: residue)
                    for j in tone.envelope.indices {
                        tone.envelope[j].time = chosen.partials[i].envelope[j].time
                        tone.envelope[j].value = (tone.envelope[j].value * 100).rounded() / 100
                    }
                    emit(tone) { j, x in residue[j] -= x }
                    chosen.partials[i] = tone
                }
            }
        }
        return try bytes(chosen) <= budget ? chosen : result
    }
}
