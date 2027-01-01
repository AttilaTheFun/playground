import Foundation

/// One ridge in a sequence of Fourier spectra. Count whole cycles between
/// measurements so pitch remains accurate even when a partial is off-bin.
struct SpectralTrack {
    typealias Peak = SpectralWindow.Peak
    let first: Int
    var peaks: [Peak]
    var power: Double
    var strongest: Int

    init(frame: Int, peak: Peak) {
        first = frame
        peaks = [peak]
        power = peak.amplitude * peak.amplitude
        strongest = 0
    }

    mutating func append(_ peak: Peak, step: Double) {
        let previous = peaks[peaks.count - 1]
        var next = peak
        let estimate = previous.cycles + step * 0.5 * (previous.frequency + peak.frequency)
        next.cycles += (estimate - peak.cycles).rounded()
        if peak.amplitude > peaks[strongest].amplitude { strongest = peaks.count }
        peaks.append(next)
        power += peak.amplitude * peak.amplitude
    }

    /// Fit phase as a quadratic in hop units. A constant oscillator or a
    /// linear chirp then needs just one frequency or two pitch points.
    private func phaseFit() -> (phase: Double, slope: Double, curvature: Double)? {
        guard peaks.count >= 3 else { return nil }
        var weight = 0.0
        var x = 0.0, x2 = 0.0, x3 = 0.0, x4 = 0.0
        var y = 0.0, xy = 0.0, x2y = 0.0
        for (i, peak) in peaks.enumerated() {
            let w = peak.amplitude * peak.amplitude
            let t = Double(i), tt = t * t
            weight += w
            x += w * t
            x2 += w * tt
            x3 += w * tt * t
            x4 += w * tt * tt
            y += w * peak.cycles
            xy += w * t * peak.cycles
            x2y += w * tt * peak.cycles
        }
        let a = x2 - x * x / weight, b = x3 - x * x2 / weight, d = x4 - x2 * x2 / weight
        let p = xy - x * y / weight, q = x2y - x2 * y / weight
        let det = a * d - b * b
        guard det > 0 else { return nil }
        let slope = (d * p - b * q) / det
        let curve = (a * q - b * p) / det
        let phase = (y - slope * x - curve * x2) / weight
        var error = 0.0
        for (i, peak) in peaks.enumerated() {
            let t = Double(i)
            let difference = peak.amplitude * (peak.cycles - phase - t * (slope + t * curve))
            error += difference * difference
        }
        return error < weight * 0.00001 ? (phase, slope, curve) : nil
    }

    func oscillator(rate: Double, hop: Int, start: Int, end: Int, channel: Int, limit: Int) -> SpectralSound.Partial {
        let dt = Double(hop) / rate
        let initial = Double(start - first) / Double(hop)
        let final = Double(end - first) / Double(hop)
        var frequency = peaks[strongest].frequency
        var cycles = peaks[strongest].cycles - (Double(strongest) - initial) * dt * frequency
        var pitch = [SpectralSound.Point]()
        if let fit = phaseFit(),
           (1...rate / 2).contains((fit.slope + 2 * fit.curvature * initial) / dt),
           (1...rate / 2).contains((fit.slope + 2 * fit.curvature * final) / dt) {
            let beginning = (fit.slope + 2 * fit.curvature * initial) / dt
            let ending = (fit.slope + 2 * fit.curvature * final) / dt
            if abs(ending - beginning) * Double(end - start) / rate < 0.05 {
                frequency = (beginning + ending) / 2
            } else {
                // A slide to almost zero can span more than 1,000:1.
                // Lower the reference Hz to keep both pitch multipliers
                // in range without clipping the ends of the slide.
                frequency = min(max(beginning, ending), 1_000 * min(beginning, ending))
                pitch = [
                    .init(sampleTime(start, rate), roundedRatio(beginning / frequency)),
                    .init(sampleTime(end, rate), roundedRatio(ending / frequency)),
                ]
            }
            cycles = fit.phase + initial * (fit.slope + initial * fit.curvature)
        } else if let trace = contour(rate: rate, hop: hop, start: start, end: end, frequency: frequency, limit: limit) {
            cycles = trace.cycles
            pitch = trace.pitch
        } else if peaks.count >= 2 {
            // Recover vibrato and bends from the local phase derivative.
            var values = [TracePoint]()
            let anchor = peaks[strongest]
            frequency = max(1, anchor.frequency)
            for i in peaks.indices {
                let left = max(0, i - 1), right = min(peaks.count - 1, i + 1)
                let derivative = (peaks[right].cycles - peaks[left].cycles) / (Double(right - left) * dt)
                let ratio = min(1_000, max(0.001, derivative / frequency))
                values.append(TracePoint(first + i * hop, ratio))
            }
            let kept = simplify(values, tolerance: 0.12 / frequency, limit: limit)
            pitch = kept.map { .init(sampleTime($0.frame, rate), roundedRatio($0.value)) }
            // Align the loudest point with its measured phase. The renderer
            // uses linear ramps, so each interval contributes its trapezoid.
            let stop = first + strongest * hop
            var previous = TracePoint(start, kept[0].value)
            cycles = anchor.cycles
            for point in kept {
                let span = point.frame - previous.frame
                if span > 0 {
                    let length = min(stop, point.frame) - previous.frame
                    let mean = previous.value + (point.value - previous.value) * 0.5 * Double(length) / Double(span)
                    cycles -= mean * frequency * Double(length) / rate
                }
                if point.frame >= stop { break }
                previous = point
            }
        }
        let radians = (cycles - cycles.rounded()) * 2 * Double.pi
        return .init(frequency: (frequency * 100_000).rounded() / 100_000, gain: 1,
                     phase: (radians * 100_000).rounded() / 100_000, channel: channel,
                     envelope: [.init(sampleTime(start, rate), 1), .init(sampleTime(end, rate), 1)],
                     pitch: pitch)
    }
}

struct TracePoint {
    let frame: Int
    let value: Double
    init(_ frame: Int, _ value: Double) { self.frame = frame; self.value = value }
}

func sampleTime(_ frame: Int, _ rate: Double) -> Double {
    (Double(frame) * 1_000_000 / rate).rounded() / 1_000_000
}

private func roundedRatio(_ value: Double) -> Double {
    (value * 10_000_000).rounded() / 10_000_000
}

/// Keep the largest vertical errors first. A straight line always reduces to
/// its two endpoints. A fixed point budget caps the size of generated Swift.
func simplify(_ values: [TracePoint], tolerance: Double, limit: Int) -> [TracePoint] {
    guard values.count > 2 else { return values }
    typealias Split = (left: Int, right: Int, index: Int, error: Double)
    func between(_ left: Int, _ right: Int) -> Split? {
        let a = values[left], b = values[right]
        let slope = (b.value - a.value) / Double(b.frame - a.frame)
        var worst = tolerance, index = -1
        for i in (left + 1)..<right {
            let estimate = a.value + slope * Double(values[i].frame - a.frame)
            let error = abs(values[i].value - estimate)
            if error > worst { index = i; worst = error }
        }
        return index < 0 ? nil : (left, right, index, worst)
    }
    let last = values.count - 1
    var kept = [0, last]
    var work = [Split]()
    if let root = between(0, last) { work.append(root) }
    while kept.count < limit, let next = work.indices.max(by: { work[$0].error < work[$1].error }) {
        let cell = work.remove(at: next)
        kept.append(cell.index)
        if let l = between(cell.left, cell.index) { work.append(l) }
        if let r = between(cell.index, cell.right) { work.append(r) }
    }
    return kept.sorted().map { values[$0] }
}
