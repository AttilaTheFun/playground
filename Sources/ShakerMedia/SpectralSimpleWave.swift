import Foundation

extension SpectralSound {
    /// Try one periodic oscillator per channel with an optional linear attack
    /// and release. A fit is only a hypothesis until the public renderer
    /// reproduces the entire interleaved PCM stream, including both edges.
    public static func simpleWave(_ input: PCMBuffer) throws -> Self? {
        try Task.checkCancellation()
        guard input.frameCount >= 32 else { return nil }
        var result = Self(sampleRate: input.sampleRate, frames: input.frameCount,
                          channels: input.channels, partials: [])
        for channel in 0..<input.channels {
            var fitter = WaveFit(input: input, channel: channel, count: input.frameCount)
            guard var partial = try fitter.identify() else {
                if fitter.first < 0 { continue } // A silent channel needs no voice.
                return nil
            }
            if fitter.count < input.frameCount {
                // The oscillator starts at the first envelope point. Rebase
                // the local curve once, keeping phase relative to that point.
                if partial.envelope.isEmpty {
                    partial.envelope = [Point(0, 1), Point(Double(fitter.count - 1) / fitter.rate, 1)]
                }
                let offset = Double(fitter.start) / fitter.rate
                partial.envelope = partial.envelope.map { Point(offset + $0.time, $0.value) }
            }
            result.partials.append(partial)
        }
        guard !result.partials.isEmpty else { return nil }
        try Task.checkCancellation()
        guard try result.render() == input else { return nil }
        try Task.checkCancellation()
        return result
    }
}

private struct WaveFit {
    typealias Partial = SpectralSound.Partial
    typealias Point = SpectralSound.Point

    let input: PCMBuffer
    let channel: Int
    var count: Int
    var start = 0
    var rate: Double { Double(input.sampleRate) }
    var duration: Double { Double(count) / rate }
    var crossings = [Int]()
    var first = -1
    var last = -1
    // The original and silence-trimmed attempts share the same work caps.
    var remainingEdges = 4_000_000
    var remainingTrials = 6

    func sample(_ i: Int) -> Double { Double(input.samples[(i + start) * input.channels + channel]) }

    /// Zero crossings must follow a half-period lattice to within a sample.
    /// Reject speech, transients and mixed signals before the fitting pass.
    mutating func identify() throws -> Partial? {
        var positive = false
        var shortest = count, longest = 0
        for i in 0..<count {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let value = sample(i)
            if value == 0 { continue }
            if first < 0 { first = i }
            else if positive != (value > 0) {
                if let previous = crossings.last {
                    let width = i - previous
                    shortest = min(shortest, width)
                    longest = max(longest, width)
                    if longest - shortest > 2 { return nil }
                }
                crossings.append(i)
            }
            last = i
            positive = value > 0
        }
        guard first >= 0, last > first else { return nil }
        // A quiet ramp can quantize to several zeros. Prefer its full
        // extent, then try once in local frame numbers without dead air.
        if let partial = try localFit() { return partial }
        let origin = max(0, first - 1), end = min(count - 1, last + 1)
        guard end - origin >= 31, origin > 0 || end < count - 1 else { return nil }
        start = origin
        count = end - origin + 1
        first -= origin
        last -= origin
        for i in crossings.indices {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            crossings[i] -= origin
        }
        return try localFit()
    }

    mutating func localFit() throws -> Partial? {
        // Full-scale signed PCM has one additional negative level.
        // Merge the endpoints only for plateau detection. The calibration
        // and final replay still check the actual signed samples.
        func plateauLevel(_ i: Int) -> Double { min(abs(sample(i)), 32_767) }
        let middle = count / 2, magnitude = plateauLevel(middle)
        if magnitude >= 1 {
            let plateau = try (middle - count / 8...middle + count / 8).allSatisfy { i in
                if i.isMultiple(of: 8192) { try Task.checkCancellation() }
                return plateauLevel(i) == magnitude
            }
            if plateau { return try square(peak: magnitude) }
        }
        if crossings.count < 2, let flank = try triangleFlank(),
           let result = try model(flank, wave: .triangle) { return result }
        for wave in [Waveform.sine, .triangle] {
            try Task.checkCancellation()
            guard let seed = try startingPoint(wave), let fit = refine(seed, wave: wave),
                  let result = try model(fit, wave: wave) else { continue }
            return result
        }
        return nil
    }

    struct Estimate {
        var hertz: Double
        var offset: Double // cycles at frame zero
        var peak: Double   // PCM units
    }

    /// A short clip can end before its first corner. For a straight
    /// middle section fit the initial triangle flank with a corner at zero.
    func triangleFlank() throws -> Estimate? {
        let range = count / 3..<count * 2 / 3
        let mid = Double(range.lowerBound + range.upperBound - 1) / 2
        var sum = 0.0, gradient = 0.0, variance = 0.0
        for i in range {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let t = Double(i) - mid
            gradient += t * sample(i)
            variance += t * t
            sum += sample(i)
        }
        let slope = gradient / variance, base = sum / Double(range.count) - mid * slope
        let peak = abs(base)
        guard peak >= 1, peak <= 32_769, slope * base < 0 else { return nil }
        let hertz = rate * abs(slope) / (4 * peak)
        guard hertz >= 1, hertz * duration < 1 else { return nil }
        return Estimate(hertz: hertz, offset: base > 0 ? 0.5 : 0, peak: peak)
    }

    func startingPoint(_ wave: Waveform) throws -> Estimate? {
        if crossings.count >= 2 {
            // Regress crossing time on event number. No FFT-bin assumption.
            let center = Double(crossings.count - 1) / 2
            var sum = 0.0, weight = 0.0, variance = 0.0
            for (index, frame) in crossings.enumerated() {
                if index.isMultiple(of: 8192) { try Task.checkCancellation() }
                let t = Double(index) - center
                let x = Double(frame) - 0.5
                sum += x
                weight += t * x
                variance += t * t
            }
            let halfPeriod = weight / variance
            let origin = sum / Double(crossings.count) - center * halfPeriod
            let crossing = sample(crossings[0]) > 0 ? 0.0 : 0.5
            let offset = crossing + (wave == .triangle ? 0.25 : 0) - origin / (2 * halfPeriod)
            return Estimate(hertz: rate / (2 * halfPeriod), offset: offset, peak: 0)
        }
        // Under one cycle a symmetric lag estimates sine curvature.
        guard wave == .sine else { return nil }
        let stride = max(1, count / 16)
        let x = count / 2, a = sample(x - stride), b = sample(x), c = sample(x + stride)
        var numerator = 0.0, denominator = 0.0
        for i in (x - stride)...(x + stride) {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            numerator += sample(i) * (sample(i - stride) + sample(i + stride))
            denominator += 2 * sample(i) * sample(i)
        }
        guard denominator > 0, abs(numerator) < denominator else { return nil }
        let angle = acos(numerator / denominator)
        let cycles = angle / (2 * .pi * Double(stride))
        let phi = atan2(2 * b * sin(angle), c - a) / (2 * .pi)
        return Estimate(hertz: cycles * rate, offset: phi - Double(x) * cycles, peak: 0)
    }

    /// Gauss-Newton refinement on the middle of the clip, using the
    /// waveform derivative to separate level, initial phase and frequency.
    /// Time is centered and scaled so the solve is stable on long inputs.
    func refine(_ seed: Estimate, wave: Waveform) -> Estimate? {
        var cycles = seed.hertz * duration, center = seed.offset + cycles * 0.5
        var peak = seed.peak
        let samples = min(2048, count / 3)
        let step = Double(count) / (3 * Double(samples))
        for iteration in 0..<9 {
            var aa = 0.0, ab = 0.0, ac = 0.0, bb = 0.0, bc = 0.0, cc = 0.0
            var ax = 0.0, bx = 0.0, cx = 0.0, energy = 0.0
            for j in 0..<samples {
                // Stagger within each stratum to avoid strobing at a
                // harmonic of the probe spacing.
                let fraction = Double((j * 613) % 997) / 997
                let i = count / 3 + Int((Double(j) + fraction) * step)
                let t = Double(i) / Double(count) - 0.5
                let position = center + cycles * t
                let phase = position - floor(position)
                let a = wave.sample(cycles: phase)
                let b = wave == .sine ? 2 * .pi * cos(2 * .pi * phase) : phase < 0.5 ? 4.0 : -4.0
                let c = b * t
                let x = sample(i)
                aa += a * a; ab += a * b; ac += a * c
                bb += b * b; bc += b * c; cc += c * c
                ax += a * x; bx += b * x; cx += c * x
                energy += x * x
            }
            guard aa > 0.001, ax > 0 else { return nil }
            peak = ax / aa
            let error = max(0, energy - ax * peak) / Double(samples)
            if (iteration >= 2 && error < 0.12) || iteration == 8 {
                guard error < 0.5, peak >= 1, peak <= 32_769 else { return nil }
                let phase = center - cycles * 0.5
                return Estimate(hertz: cycles / duration, offset: phase - phase.rounded(), peak: peak)
            }
            bb -= ab * ab / aa; cc -= ac * ac / aa; bc -= ab * ac / aa
            bx -= ab * peak; cx -= ac * peak
            let det = bb * cc - bc * bc
            guard det > 1e-8 else { return nil }
            center += (bx * cc - cx * bc) / det / peak
            cycles += (cx * bb - bx * bc) / det / peak
            guard (0...Double(count) / 2).contains(cycles), center.isFinite else { return nil }
        }
        return nil
    }

    /// For a square wave every observed sign change puts a pair of linear
    /// inequalities on frequency and phase. Intersect them and tighten the
    /// frequency interval using the two constraints that disagree most.
    mutating func square(peak: Double) throws -> Partial? {
        guard let a = crossings.first, let b = crossings.last else {
            // A single gated plateau has no observable period. Use one
            // half-cycle spanning the clip, never accept constant DC.
            guard first > 0, last < count - 1, duration <= 0.5 else { return nil }
            let fit = Estimate(hertz: 0.5 / duration, offset: sample(first) > 0 ? 0 : 0.5, peak: peak)
            guard let points = try envelope(fit, wave: .square) else { return nil }
            return try calibrated(fit, wave: .square, points: points)
        }
        let sign = sample(a) > 0 ? 0.0 : 0.5
        let turns = Double(crossings.count - 1) * 0.5
        var low = max(1, turns * rate / Double(b - a + 1))
        var high = min(0.495 * rate, (turns + 0.5) * rate / Double(max(1, b - a)))
        for _ in 0..<24 {
            remainingEdges -= crossings.count
            guard high >= low, remainingEdges >= 0 else { return nil }
            let hertz = simpleNumber(low, high)
            let scale = hertz / rate
            var left = (frame: first, cycle: sign - 0.5)
            var right = (frame: last, cycle: sign + turns + 0.5)
            var minimum = left.cycle - scale * Double(first)
            var maximum = right.cycle - scale * Double(last)
            for (j, frame) in crossings.enumerated() {
                if j.isMultiple(of: 8192) { try Task.checkCancellation() }
                let cycle = sign + Double(j) * 0.5
                let lower = cycle - scale * Double(frame)
                let upper = cycle - scale * Double(frame - 1)
                if lower > minimum { minimum = lower; left = (frame, cycle) }
                if upper < maximum { maximum = upper; right = (frame - 1, cycle) }
            }
            if maximum > minimum {
                var offset = (minimum + maximum) / 2
                if minimum <= 0 && maximum > 0 { offset = 0 }
                let fit = Estimate(hertz: hertz, offset: offset - offset.rounded(), peak: peak)
                guard let points = try envelope(fit, wave: .square) else { return nil }
                return try calibrated(fit, wave: .square, points: points)
            }
            let span = left.frame - right.frame
            guard span != 0 else { return nil }
            let boundary = (left.cycle - right.cycle) * rate / Double(span)
            if span > 0 { low = max(low, boundary.nextUp) }
            else { high = min(high, boundary.nextDown) }
        }
        return nil
    }

    func simpleNumber(_ low: Double, _ high: Double) -> Double {
        let mid = (low + high) / 2
        var factor = 1.0
        for _ in 0..<10 {
            let value = (mid * factor).rounded() / factor
            if value >= low && value <= high { return value }
            factor *= 10
        }
        return mid
    }

    /// Estimate the length of a linear fade from its unsaturated portion
    /// using a weighted slope, ignoring zeros near oscillator crossings.
    func envelope(_ fit: Estimate, wave: Waveform) throws -> [Point]? {
        func ramp(_ reverse: Bool) throws -> Int? {
            var top = 0.0, bottom = 0.0
            var needsFade = false
            for distance in 0...count / 2 {
                if distance.isMultiple(of: 4096) { try Task.checkCancellation() }
                let index = reverse ? count - 1 - distance : distance
                let phase = Double(index) * fit.hertz / rate + fit.offset
                let target = fit.peak * abs(wave.sample(cycles: phase))
                guard target > 3 else { continue }
                let value = abs(sample(index))
                if abs(target - value) <= 1 { break }
                guard value <= target + 1 else { return nil }
                needsFade = true
                let x = target * Double(distance)
                top += x * x
                bottom += x * value
            }
            if !needsFade { return 0 }
            if bottom == 0 { return 1 }
            let estimate = (top / bottom).rounded()
            return (1...Double(count)).contains(estimate) ? Int(estimate) : nil
        }
        guard let attack = try ramp(false), let release = try ramp(true),
              attack + release < count else { return nil }
        if attack == 0 && release == 0 { return [] }
        var points = [Point]()
        if attack > 0 { points.append(Point(0, 0)) }
        points.append(Point(Double(attack) / rate, 1))
        let hold = count - 1 - release
        if hold > attack { points.append(Point(Double(hold) / rate, 1)) }
        if release > 0 { points.append(Point(Double(count - 1) / rate, 0)) }
        return points
    }

    mutating func model(_ fit: Estimate, wave: Waveform) throws -> Partial? {
        guard fit.hertz.isFinite, fit.offset.isFinite,
              let points = try envelope(fit, wave: wave) else { return nil }
        let uncertainty = 2 / max(1, fit.peak)
        func candidates(_ value: Double, tolerance: Double) -> [Double] {
            var result = [Double]()
            var scale = 1.0
            for _ in 0..<9 {
                let next = (value * scale).rounded() / scale
                if abs(value - next) < tolerance, next != result.last { result.append(next) }
                scale *= 10
            }
            if value != result.last { result.append(value) }
            return result
        }
        let phase = fit.offset * 2 * .pi
        let frequencies = candidates(fit.hertz, tolerance: uncertainty / duration)
        var phases = candidates(phase, tolerance: 2 * .pi * uncertainty)
        // A phase may have been expressed in radians or as a small fraction
        // of a period. Several fractions can be compatible with the fit.
        // Prefer the closest one, keeping the denominator bounded.
        var nearest = 0.0
        for divisor in 1...128 {
            let multiple = (fit.offset * Double(divisor)).rounded()
            let fraction = multiple / Double(divisor)
            if abs(fraction - fit.offset) < abs(nearest - fit.offset) { nearest = fraction }
        }
        if abs(nearest - fit.offset) <= uncertainty {
            let radians = nearest * 2 * .pi
            if !phases.contains(radians) { phases.insert(radians, at: 0) }
        }
        // A decimal initial phase outside ±π has an irrational wrapped
        // representation. Try both equivalent branches before giving up.
        let shifted = phase > 0 ? phase - 2 * .pi : phase + 2 * .pi
        let alternate = candidates(shifted, tolerance: 2 * .pi * uncertainty)
        if let simple = alternate.first, abs(simple) <= 2 * .pi {
            phases.insert(simple, at: min(1, phases.count))
        }
        for radians in phases {
            // Frequency and initial phase estimates are correlated, especially
            // in short clips. Also try keeping the fitted midpoint fixed when
            // rounding the initial phase.
            let difference = (phase - radians).remainder(dividingBy: 2 * .pi)
            let centered = fit.hertz + difference / (.pi * duration)
            let anchored = candidates(centered, tolerance: uncertainty / duration)
            let options = frequencies + anchored.filter { !frequencies.contains($0) }
            for hz in options where hz >= 1 && hz < rate * 0.495 {
                let trial = Estimate(hertz: hz, offset: radians / (2 * .pi), peak: fit.peak)
                guard plausible(trial, wave: wave, points: points) else { continue }
                guard remainingTrials > 0 else { return nil }
                remainingTrials -= 1
                if let partial = try calibrated(trial, wave: wave, points: points) { return partial }
            }
        }
        return nil
    }

    /// A small distributed sample rejects incompatible parameter rounding
    /// before a full pass through the oscillator.
    func plausible(_ fit: Estimate, wave: Waveform, points: [Point]) -> Bool {
        var level = SpectralSound.Curve(points, rate: rate)
        var low = 0.0, high = 32_768.0
        for j in 0..<128 {
            let i = j * (count - 1) / 127
            let unit = wave.sample(cycles: Double(i) * fit.hertz / rate + fit.offset) * level.at(i, directRamp: wave != .sine)
            let value = sample(i)
            if unit * value < 0 { return false }
            if abs(unit) > 0.00001 {
                low = max(low, (abs(value) - 0.5001) / abs(unit))
                high = min(high, (abs(value) + 0.5001) / abs(unit))
                if low > high { return false }
            }
        }
        return true
    }

    /// Each quantized sample defines an interval of possible amplitudes.
    /// Use their intersection, then let the caller require exact replay.
    func calibrated(_ fit: Estimate, wave: Waveform, points: [Point]) throws -> Partial? {
        try Task.checkCancellation()
        let model = SpectralSound(sampleRate: input.sampleRate, frames: count, partials: [])
        var tone = Partial(frequency: fit.hertz, gain: 1, phase: fit.offset * 2 * .pi,
                           channel: channel, envelope: points, wave: wave)
        var low = 0.0, high = 32_768.0
        enum FitError: Error { case incompatible }
        do {
            try model.emit(tone) { i, unit in
                if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                let value = sample(i)
                if unit == 0 || unit * value < 0 {
                    if value != 0 { throw FitError.incompatible }
                    return
                }
                low = max(low, (abs(value) - 0.5) / abs(unit))
                if value != 32_767 { high = min(high, (abs(value) + 0.5) / abs(unit)) }
                guard low <= high else { throw FitError.incompatible }
            }
        } catch FitError.incompatible { return nil }
        try Task.checkCancellation()
        guard low <= high else { return nil }
        let midpoint = (low + high) / 2
        let integer = midpoint.rounded()
        if integer >= low - 1e-9 && integer < high + 1e-9 { tone.gain = integer / 32_768 }
        else { tone.gain = simpleNumber(low / 32_768, high.nextDown / 32_768) }
        return tone
    }
}
