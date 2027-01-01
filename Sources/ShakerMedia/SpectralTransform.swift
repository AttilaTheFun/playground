import Foundation

/// A centered Blackman window and a radix-2 FFT. Centering before the
/// transform makes every peak's phase refer to the same instant, including
/// peaks that move between bins. Scratch space and roots are reused.
struct SpectralWindow {
    let size: Int
    let length: Int
    private let weights: [Double]
    private let order: [Int]
    private let cosine: [Double]
    private let sine: [Double]
    private let amplitudeScale: Double
    private let powerScale: Double
    private var real: [Double]
    private var imaginary: [Double]
    private var power: [Double]

    init(size: Int, padding: Int) {
        self.size = size
        let n = size * padding
        length = n
        let window = (0..<size).map { i -> Double in
            let angle = 2 * Double.pi * Double(i) / Double(size)
            return 0.42 - 0.50 * cos(angle) + 0.08 * cos(2 * angle)
        }
        weights = window
        amplitudeScale = 2 / window.reduce(0, +)
        powerScale = 2 / (Double(n) * window.reduce(0) { $0 + $1 * $1 })
        let scale = 2 * Double.pi / Double(n)
        cosine = (0..<n / 2).map { cos(Double($0) * scale) }
        sine = (0..<n / 2).map { -sin(Double($0) * scale) }
        var indices = [Int](repeating: 0, count: n)
        for i in 1..<n {
            indices[i] = (indices[i >> 1] >> 1) + ((i & 1) * (n >> 1))
        }
        order = (0..<size).map { indices[($0 + n - size / 2) & (n - 1)] }
        real = .init(repeating: 0, count: n)
        imaginary = real
        power = .init(repeating: 0, count: n / 2 + 1)
    }

    mutating func measure(_ samples: [Double], at center: Int) {
        let n = length
        if size < n {
            for i in real.indices { real[i] = 0 }
        }
        for i in imaginary.indices { imaginary[i] = 0 }
        let start = center - size / 2
        for i in 0..<size {
            let index = start + i
            real[order[i]] = samples.indices.contains(index) ? samples[index] * weights[i] : 0
        }
        var half = 1
        while half < n {
            let stride = n / (2 * half)
            var base = 0
            while base < n {
                for j in 0..<half {
                    let a = base + j, b = a + half
                    let c = cosine[j * stride], s = sine[j * stride]
                    let x = real[b] * c - imaginary[b] * s
                    let y = real[b] * s + imaginary[b] * c
                    real[b] = real[a] - x
                    imaginary[b] = imaginary[a] - y
                    real[a] += x
                    imaginary[a] += y
                }
                base += 2 * half
            }
            half *= 2
        }
        for i in power.indices {
            power[i] = real[i] * real[i] + imaginary[i] * imaginary[i]
        }
    }

    func energy(_ bins: Range<Int>) -> Double {
        var sum = 0.0
        for bin in bins { sum += power[bin] }
        // In a one-sided spectrum only the interior bins have a mirror.
        if bins.contains(0) { sum -= power[0] * 0.5 }
        if bins.contains(length / 2) { sum -= power[length / 2] * 0.5 }
        return sum * powerScale
    }

    struct Peak {
        var frequency: Double
        var amplitude: Double
        var cycles: Double
        var fraction: Double
    }

    func peaks(rate: Double, floor: Double, limit: Int) -> [Peak] {
        let binWidth = rate / Double(length)
        let total = energy(1..<power.endIndex)
        guard total > 0 else { return [] }
        let threshold = max(floor * floor, total * 0.00025) / (amplitudeScale * amplitudeScale)
        var candidates = [Peak]()
        for k in 1..<power.count - 1 {
            let peak = power[k]
            guard peak > threshold, peak > power[k - 1], peak >= power[k + 1] else { continue }
            // Fit the top of each lobe in log power to estimate frequencies
            // between bins. The phases on either side interpolate on a circle.
            let left = log(max(power[k - 1], 1e-28)) - log(peak)
            let right = log(max(power[k + 1], 1e-28)) - log(peak)
            let offset = left + right < 0 ? 0.5 * (left - right) / (left + right) : 0
            let hz = (Double(k) + offset) * binWidth
            guard hz >= 18, hz < rate * 0.498 else { continue }
            let amplitude = sqrt(peak * exp(0.25 * (right - left) * offset)) * amplitudeScale
            let fraction = 0.5 * amplitude * amplitude / total
            if fraction < 0.07 {
                // A peak on a broad bed of noise is better modeled by a band.
                // Measure outside the main lobe on both sides.
                var mean = 0.0, count = 0.0
                for j in max(1, k - 12)...min(power.count - 1, k + 12) where abs(j - k) >= 6 {
                    mean += min(power[j], peak)
                    count += 1
                }
                if count > 0, peak * count < mean * 8 { continue }
            }
            let cross = real[k - 1] * imaginary[k + 1] - imaginary[k - 1] * real[k + 1]
            let dot = real[k - 1] * real[k + 1] + imaginary[k - 1] * imaginary[k + 1]
            let phase = atan2(imaginary[k], real[k]) + offset * 0.5 * atan2(cross, dot)
            candidates.append(Peak(frequency: hz, amplitude: amplitude,
                                   cycles: phase / (2 * .pi) + 0.25, fraction: fraction))
        }
        candidates.sort { $0.amplitude > $1.amplitude }
        if candidates.count > limit { candidates.removeLast(candidates.count - limit) }
        return candidates
    }
}
