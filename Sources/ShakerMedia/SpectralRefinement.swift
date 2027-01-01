import Foundation

extension SpectralSound {
    /// Refit each oscillator in the presence of all the others, including
    /// after Compact removes envelope knots. Bound the work on longer clips.
    /// A pass neither adds controls nor stores samples.
    func polishing(_ input: PCMBuffer, detail: Detail) throws -> Self {
        guard partials.count >= 2, frames <= sampleRate * 3 else { return self }
        var result = self
        for channel in 0..<channels {
            let list = partials.indices.filter { partials[$0].channel == channel }
            guard !list.isEmpty else { continue }
            var residue = stride(from: channel, to: input.samples.count, by: channels).map {
                Double(input.samples[$0]) / 32_768
            }
            let total = residue.reduce(0.0) { $0 + $1 * $1 }
            for i in list { emit(partials[i]) { frame, x in residue[frame] -= x } }
            guard residue.reduce(0.0, { $0 + $1 * $1 }) > total * 0.0005 else { continue }
            for _ in 0..<(detail == .compact ? 2 : 3) {
                for i in list {
                    try Task.checkCancellation()
                    let old = result.partials[i]
                    guard old.wave == .sine, old.envelope.count >= 2 else { continue }
                    var tone = old
                    var gain = 0.0
                    emit(old) { frame, x in
                        residue[frame] += x
                        gain += x * (2 * residue[frame] - x)
                    }
                    refit(&tone, to: residue)
                    alignPitch(&tone, with: residue)
                    refit(&tone, to: residue)
                    var trial = 0.0
                    emit(tone) { frame, x in trial += x * (2 * residue[frame] - x) }
                    if trial > gain { result.partials[i] = tone }
                    emit(result.partials[i]) { frame, x in residue[frame] -= x }
                }
            }
        }
        let next = detail == .compact ? try result.compacted(maximum: 96 * 1_024) : result
        guard try MediaDocument.audio(AudioRecipe(source: .synthesized(next))).swiftSource().utf8.count <= 131_072
        else { return self }
        return try next.squaredError(against: input) < squaredError(against: input) ? next : self
    }

    /// Compare complete candidates before scoring the final choice. The
    /// addition fits in Int64 even for 1.2 million opposite full-scale pairs.
    func squaredError(against input: PCMBuffer) throws -> Int64 {
        let output = try render()
        guard output.samples.count == input.samples.count else { throw MediaFailure.invalidAudio }
        var energy: Int64 = 0
        for (i, value) in input.samples.enumerated() {
            if i % 16_384 == 0 { try Task.checkCancellation() }
            let difference = Int64(value) - Int64(output.samples[i])
            energy += difference * difference
        }
        return energy
    }

    /// The envelope interpolates linearly, so every sample contributes to
    /// two adjacent parameters and the system of equations is tridiagonal.
    func refit(_ tone: inout Partial, to target: [Double]) {
        let curve = tone.envelope
        let times = curve.map { Int(($0.time * Double(sampleRate)).rounded()) }
        var basis = tone
        basis.gain = 1
        basis.envelope = [.init(curve[0].time, 1), .init(curve[curve.count - 1].time, 1)]
        var diagonal = Array(repeating: 1e-7, count: times.count)
        var off = Array(repeating: 0.0, count: times.count)
        var rhs = off
        var j = 1
        emit(basis) { frame, value in
            while frame > times[j] { j += 1 }
            let t = Double(frame - times[j - 1]) / Double(times[j] - times[j - 1])
            let a = (1 - t) * value, b = t * value
            diagonal[j - 1] += a * a
            diagonal[j] += b * b
            off[j - 1] += a * b
            rhs[j - 1] += a * target[frame]
            rhs[j] += b * target[frame]
        }
        for k in 1..<times.count {
            let scale = off[k - 1] / diagonal[k - 1]
            diagonal[k] -= scale * off[k - 1]
            rhs[k] -= scale * rhs[k - 1]
        }
        var last = 0.0
        for k in times.indices.reversed() {
            last = (rhs[k] - off[k] * last) / diagonal[k]
            rhs[k] = last
        }
        let maximum = rhs.reduce(0.0) { max($0, abs($1)) }
        guard maximum > 0.000005, maximum <= min(4, tone.gain * 3) else { return }
        tone.gain = (maximum * 100_000).rounded() / 100_000
        tone.envelope = zip(times, rhs).map { frame, value in
            let time = (Double(frame) * 100_000 / Double(sampleRate)).rounded() / 100_000
            return Point(time, (value / maximum * 1_000).rounded() / 1_000)
        }
    }
}
