import Foundation

extension SpectralSound {
    /// Leave space for measured detail in a short Compact patch. Keep every
    /// voice, its exact start and stop frames and the spacing of pitch nodes.
    /// The caller compares the finished reconstruction with the old one.
    func reservingBytes(_ bytes: Int, input: PCMBuffer) throws -> Self? {
        let cap = min(96 * 1_024, max(4_096, frames * channels / 5))
        guard (0..<cap).contains(bytes), input.frameCount == frames, input.channels == channels,
              input.sampleRate == sampleRate else { return nil }
        let budget = cap - bytes
        func size(_ value: Self) throws -> Int {
            try MediaDocument.audio(AudioRecipe(source: .synthesized(value))).swiftSource().utf8.count
        }
        if try size(self) <= budget { return self }
        guard frames <= sampleRate * 3 else { return nil }
        let rate = Double(sampleRate)
        var next = self
        // A three-point attack has only one peak. Moving or removing
        // it can turn a short impact into a click for very little saving.
        // Leave these voices untouched, including in the final refit.
        for i in partials.indices {
            var tone = partials[i]
            guard tone.wave == .sine, tone.envelope.count > 3 else { continue }
            // Milliseconds can usually name a node on the analysis grid.
            // Preserve sub-millisecond events and never move an endpoint.
            for k in 1..<(tone.envelope.count - 1) {
                let time = tone.envelope[k].time
                let rounded = (time * 1_000).rounded() / 1_000
                if abs(rounded - time) < 0.0002,
                   rounded - tone.envelope[k - 1].time >= 1 / rate,
                   tone.envelope[k + 1].time - rounded >= 1 / rate {
                    tone.envelope[k].time = rounded
                }
            }
            for k in tone.envelope.indices {
                tone.envelope[k].value = (tone.envelope[k].value * 100).rounded() / 100
            }
            next.partials[i] = tone
        }

        // Removing a knot makes a triangle of error. Its integrated energy
        // is proportional to squared height times base. Recompute neighbors
        // after each removal, and check the actual serialized size at the end.
        // SpectralSound.curve prints five entries per row. Crossing from
        // two rows to one removes both indents and the closing line.
        func indentationSaved(_ count: Int) -> Int {
            count == 6 ? 47 : (count % 5 == 1 ? 24 : 0)
        }
        var remaining = 256
        for _ in 0..<3 {
            try Task.checkCancellation()
            var excess = try size(next) - budget
            while excess > 0 {
                guard remaining > 0 else { return nil }
                remaining -= 1
                if remaining.isMultiple(of: 32) { try Task.checkCancellation() }
                var best = Double.infinity, voice = 0, point = 0
                for (i, tone) in next.partials.enumerated() {
                    let envelope = tone.envelope
                    guard tone.wave == .sine, envelope.count > 3 else { continue }
                    let saving = Double(13 + indentationSaved(envelope.count))
                    for k in 1..<(envelope.count - 1) {
                        let a = envelope[k - 1], b = envelope[k], c = envelope[k + 1]
                        let width = c.time - a.time
                        let estimate = a.value + (c.value - a.value) * ((b.time - a.time) / width)
                        let delta = (b.value - estimate) * tone.gain
                        let loss = width * delta * delta / saving
                        if loss < best { best = loss; voice = i; point = k }
                    }
                }
                guard best.isFinite else { return nil }
                let n = next.partials[voice].envelope.count
                let dropped = next.partials[voice].envelope.remove(at: point)
                excess -= "\(dropped.time): \(dropped.value), ".utf8.count
                excess -= indentationSaved(n)
            }
            // Solve for levels at the retained knots against the real sound,
            // allowing for other voices in the same frequency band.
            for channel in 0..<channels {
                let indices = next.partials.indices.filter { next.partials[$0].channel == channel }
                var target = stride(from: channel, to: input.samples.count, by: channels).map {
                    Double(input.samples[$0]) / 32_768
                }
                for i in indices { emit(next.partials[i]) { j, x in target[j] -= x } }
                for i in indices {
                    try Task.checkCancellation()
                    var tone = next.partials[i]
                    guard tone.wave == .sine, partials[i].envelope.count > 3 else { continue }
                    emit(tone) { j, x in target[j] += x }
                    refit(&tone, to: target)
                    for _ in 0..<2 {
                        placeKnots(&tone, in: target)
                        refit(&tone, to: target)
                    }
                    for k in tone.envelope.indices {
                        let ms = (tone.envelope[k].time * 1_000).rounded() / 1_000
                        if (tone.envelope[k].time * rate).rounded() == (ms * rate).rounded() {
                            tone.envelope[k].time = ms
                        }
                        tone.envelope[k].value = (tone.envelope[k].value * 100).rounded() / 100
                    }
                    let last = tone.envelope.count - 1
                    for k in [0, last] where next.partials[i].envelope[k].value == 0 {
                        tone.envelope[k].value = 0
                    }
                    if tone.envelope.count == 3, tone.envelope[0].value == 0, tone.envelope[2].value == 0,
                       abs(tone.envelope[1].value * tone.gain) < 1.0 / 32_768 {
                        // A free-end fit can leave an inaudible peak when
                        // both ends are put back at zero. Fit the triangle
                        // with both edges fixed to recover its best peak.
                        placeKnots(&tone, in: target)
                        tone.envelope[1].value = (tone.envelope[1].value * 100).rounded() / 100
                    }
                    emit(tone) { j, x in target[j] -= x }
                    next.partials[i] = tone
                }
            }
            if try size(next) <= budget { return next }
        }
        return nil
    }
}

extension SpectralSound {
    // Between two fixed neighbors the carrier level is a straight line plus
    // a triangle. At any proposed knot time its best height is the projection
    // of the difference onto the modulated triangle. Accumulate the left and
    // right moments once, so trying every millisecond still takes linear time.
    func placeKnots(_ tone: inout Partial, in target: [Double]) {
        let count = tone.envelope.count
        guard count > 2 else { return }
        let rate = Double(sampleRate)
        var frames = tone.envelope.map { Int(($0.time * rate).rounded()) }
        let first = frames[0]
        var basis = [Double](repeating: 0, count: frames[count - 1] - first + 1)
        var unit = tone
        unit.envelope = [Point(tone.envelope[0].time, 1), Point(tone.envelope[count - 1].time, 1)]
        emit(unit) { j, value in basis[j - first] = value }
        for k in 1..<(count - 1) {
            let l = frames[k - 1], r = frames[k + 1]
            guard r - l > sampleRate / 300 else { continue }
            let start = tone.envelope[k - 1].value
            let slope = (tone.envelope[k + 1].value - start) / Double(r - l)
            var left = 0.0, right = 0.0, leftPower = 0.0, rightPower = 0.0
            for j in (l + 1)..<r {
                let v = basis[j - first]
                let delta = target[j] - v * (start + slope * Double(j - l))
                let b = v * Double(r - j)
                right += b * delta
                rightPower += b * b
            }
            var j = l + 1
            var best = 0.0
            let begin = (l * 1_000) / sampleRate + 1
            let end = (r * 1_000 + sampleRate - 1) / sampleRate
            for ms in begin..<end {
                let frame = Int((Double(ms) / 1_000 * rate).rounded())
                guard frame > l, frame < r else { continue }
                while j <= frame {
                    let v = basis[j - first]
                    let delta = target[j] - v * (start + slope * Double(j - l))
                    let a = v * Double(j - l), b = v * Double(r - j)
                    left += a * delta
                    right -= b * delta
                    leftPower += a * a
                    rightPower -= b * b
                    j += 1
                }
                let a = Double(frame - l), b = Double(r - frame)
                let dot = left / a + right / b
                let norm = leftPower / (a * a) + rightPower / (b * b)
                let saving = dot * dot / max(norm, 1e-12)
                let level = start + slope * a + dot / max(norm, 1e-12)
                guard saving > best, abs(level) <= 1.0 else { continue }
                best = saving
                tone.envelope[k] = Point(Double(ms) / 1_000, level)
                frames[k] = frame
            }
        }
    }
}
