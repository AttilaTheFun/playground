import Foundation

extension SpectralSound {
    /// Phase is the integral of the pitch curve. A small change in a pitch
    /// control rotates every later sample. Solve for these corrections
    /// together using a first order expansion around the current oscillator.
    func alignPitch(_ tone: inout Partial, with target: [Double]) {
        let curve = tone.pitch
        let rate = Double(sampleRate)
        guard (2...80).contains(curve.count),
              let a = tone.envelope.first, let b = tone.envelope.last else { return }
        let times = curve.map { Int(($0.time * rate).rounded()) }
        let first = Int((a.time * rate).rounded()), last = Int((b.time * rate).rounded())
        guard first <= times[0], last >= times[times.count - 1], last < frames else { return }
        let count = times.count + 1
        let scale = Double(last - first) / Double(count)
        // A change of one radian over a typical interval.
        let step = rate / (2 * Double.pi * tone.frequency * scale)
        var error = [Double](repeating: 0, count: last + 1 - first)
        var derivative = error
        var cosine = tone
        cosine.phase += Double.pi / 2
        emit(tone) { frame, sample in error[frame - first] = target[frame] - sample }
        emit(cosine) { frame, sample in derivative[frame - first] = sample }
        var matrix = Array(repeating: 0.0, count: count * count)
        var rhs = Array(repeating: 0.0, count: count)
        var prefix = rhs
        prefix[0] = 1
        // On one pitch interval the integrated perturbation is a quadratic
        // in time. Accumulate its moments once, then update the small system
        // at the boundary, independent of the number of samples in between.
        for j in 0...times.count {
            let left = max(1, j), right = min(count - 1, j + 1)
            let lo = j == 0 ? first : times[j - 1]
            let hi = j == times.count ? last + 1 : times[j]
            guard hi > lo else { continue }
            let n = Double(hi - lo)
            var aa = 0.0, ab = 0.0, ac = 0.0, bb = 0.0, bc = 0.0, cc = 0.0
            var xa = 0.0, xb = 0.0, xc = 0.0
            for frame in lo..<hi {
                let t = Double(frame - lo)
                let a = derivative[frame - first]
                let c = a * t * t / (2 * n * scale)
                let b = a * t / scale - c
                let x = error[frame - first]
                aa += a * a
                ab += a * b
                ac += a * c
                bb += b * b
                bc += b * c
                cc += c * c
                xa += x * a
                xb += x * b
                xc += x * c
            }
            for i in 0...left {
                let p = prefix[i]
                rhs[i] += xa * p
                for k in 0...left { matrix[i * count + k] += aa * p * prefix[k] }
                matrix[left * count + i] += ab * p
                matrix[i * count + left] += ab * p
                matrix[right * count + i] += ac * p
                matrix[i * count + right] += ac * p
            }
            rhs[left] += xb
            rhs[right] += xc
            matrix[left * count + left] += bb
            matrix[left * count + right] += bc
            matrix[right * count + left] += bc
            matrix[right * count + right] += cc
            prefix[left] += n / (2 * scale)
            prefix[right] += n / (2 * scale)
        }
        // A weak ridge stabilizes pitch knots in a silent attack or tail.
        let ridge = max(1e-12, matrix[0] * 0.00002)
        for i in 0..<count {
            matrix[i * count + i] += ridge
            let pivot = matrix[i * count + i]
            guard pivot > 0 else { return }
            for j in (i + 1)..<count {
                let factor = matrix[j * count + i] / pivot
                rhs[j] -= factor * rhs[i]
                for k in (i + 1)..<count {
                    matrix[j * count + k] -= factor * matrix[i * count + k]
                }
            }
        }
        for i in rhs.indices.reversed() {
            for k in (i + 1)..<count { rhs[i] -= matrix[i * count + k] * rhs[k] }
            rhs[i] /= matrix[i * count + i]
        }
        var adjusted = curve
        for i in curve.indices {
            let value = curve[i].value + rhs[i + 1] * step
            guard (0.001...1_000).contains(value) else { return }
            adjusted[i].value = (value * 10_000_000).rounded() / 10_000_000
            adjusted[i].time = (Double(times[i]) * 100_000 / rate).rounded() / 100_000
        }
        tone.pitch = adjusted
        tone.phase = (((tone.phase + rhs[0]).remainder(dividingBy: 2 * .pi) * 100_000).rounded()) / 100_000
    }
}
