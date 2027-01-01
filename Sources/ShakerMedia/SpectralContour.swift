import Foundation

extension SpectralTrack {
    /// Select phase landmarks rather than thinning the instantaneous pitch.
    /// A small sustained frequency error can otherwise rotate the oscillator
    /// halfway round a cycle on a long piano or string decay.
    func contour(rate: Double, hop: Int, start: Int, end: Int, frequency: Double, limit: Int)
        -> (cycles: Double, pitch: [SpectralSound.Point])? {
        guard limit >= 3, peaks.count > 3 else { return nil }
        let lo = max(0, (start - first + hop - 1) / hop)
        let hi = min(peaks.count - 1, (end - first) / hop)
        guard hi > lo else { return nil }

        // Keep swaps of dominance between faint partials from displacing
        // the well-measured landmarks surrounding the main attack.
        let maximum = peaks[strongest].amplitude
        typealias Split = (left: Int, right: Int, at: Int, error: Double)
        func worst(_ left: Int, _ right: Int) -> Split? {
            let span = Double(right - left)
            let slope = (peaks[right].cycles - peaks[left].cycles) / span
            var largest = 0.004
            var at = -1
            for i in (left + 1)..<right {
                let expected = peaks[left].cycles + Double(i - left) * slope
                let error = abs(peaks[i].cycles - expected) * sqrt(peaks[i].amplitude / maximum)
                if error > largest { at = i; largest = error }
            }
            return at < 0 ? nil : (left, right, at, largest)
        }
        var chosen = [lo, hi]
        var work = [Split]()
        if let root = worst(lo, hi) { work.append(root) }
        while 2 * chosen.count + 1 <= limit,
              let k = work.indices.max(by: { work[$0].error < work[$1].error }) {
            let piece = work.remove(at: k)
            chosen.append(piece.at)
            if let left = worst(piece.left, piece.at) { work.append(left) }
            if let right = worst(piece.at, piece.right) { work.append(right) }
        }
        chosen.sort()
        // A linear pitch segment integrates to its mean frequency times
        // duration. Use one midpoint to match the observed cycle count on
        // every interval, even when the neighboring slopes differ.
        let period = Double(hop) / rate
        let average = zip(chosen, chosen.dropFirst()).map { a, b in
            (peaks[b].cycles - peaks[a].cycles) / (period * Double(b - a))
        }
        var slopes = [average[0]]
        for i in 1..<average.count { slopes.append((average[i - 1] + average[i]) * 0.5) }
        slopes.append(average[average.count - 1])
        var pitch = [SpectralSound.Point]()
        func add(_ frame: Int, _ hertz: Double) {
            let ratio = (hertz / frequency * 10_000_000).rounded() / 10_000_000
            pitch.append(.init(sampleTime(frame, rate), ratio))
        }
        for i in average.indices {
            let frame = first + chosen[i] * hop
            add(frame, slopes[i])
            let middle = 2 * average[i] - (slopes[i] + slopes[i + 1]) * 0.5
            add(frame + (chosen[i + 1] - chosen[i]) * hop / 2, middle)
        }
        add(first + hi * hop, slopes[slopes.count - 1])
        guard pitch.allSatisfy({ (0.001...1000).contains($0.value) }) else { return nil }
        let cycles = peaks[lo].cycles - slopes[0] * (Double(first + lo * hop - start) / rate)
        return (cycles, pitch)
    }
}
