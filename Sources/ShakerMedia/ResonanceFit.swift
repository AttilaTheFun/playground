import Foundation

/// Slowly changing sine and cosine amplitudes describe one resonance even
/// when a short Fourier window cannot separate beating low notes. Each
/// linear segment touches only its endpoints. The least-squares system
/// is block tridiagonal, with two amplitude unknowns per knot.
struct ResonanceFit {
    private struct Matrix {
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0

        static func * (x: Self, y: Self) -> Self {
            .init(a: x.a * y.a + x.b * y.c, b: x.a * y.b + x.b * y.d,
                  c: x.c * y.a + x.d * y.c, d: x.c * y.b + x.d * y.d)
        }

        static func * (x: Self, y: SIMD2<Double>) -> SIMD2<Double> {
            .init(x.a * y.x + x.b * y.y, x.c * y.x + x.d * y.y)
        }

        static func - (x: Self, y: Self) -> Self {
            .init(a: x.a - y.a, b: x.b - y.b, c: x.c - y.c, d: x.d - y.d)
        }

        mutating func add(_ x: Double, _ y: Double, weight: Double) {
            a += weight * x * x
            b += weight * x * y
            c = b
            d += weight * y * y
        }

        var inverse: Self? {
            let determinant = a * d - b * c
            guard determinant > 1e-6 else { return nil }
            return .init(a: d / determinant, b: -b / determinant,
                         c: -c / determinant, d: a / determinant)
        }
    }

    private var diagonal = Matrix()
    private var cross = Matrix()
    private var rhs = SIMD2<Double>(repeating: 0)

    static func amplitudes(_ input: [Double], at frames: [Int],
                           frequency: Double, rate: Double) throws -> [SIMD2<Double>]? {
        let angle = 2 * Double.pi * frequency / rate
        let ds = sin(angle), dc = cos(angle)
        var sine = 0.0, cosine = 1.0
        var system = [Self](repeating: .init(), count: frames.count)
        for k in 1..<frames.count {
            if k % 12 == 1 { try Task.checkCancellation() }
            let first = frames[k - 1], end = frames[k]
            var left = system[k - 1], right = Self()
            let step = 1 / Double(end - first)
            for i in first..<end {
                let b = Double(i - first) * step, a = 1 - b
                left.diagonal.add(sine, cosine, weight: a * a)
                right.diagonal.add(sine, cosine, weight: b * b)
                left.cross.add(sine, cosine, weight: a * b)
                let projected = SIMD2(sine, cosine) * input[i]
                left.rhs += projected * a
                right.rhs += projected * b
                let next = sine * dc + cosine * ds
                cosine = cosine * dc - sine * ds
                sine = next
            }
            system[k - 1] = left
            system[k] = right
        }

        // Eliminate the preceding knot in each row, then back substitute.
        var off = Matrix()
        for i in system.indices {
            var row = system[i]
            if i > 0 {
                row.diagonal = row.diagonal - off * system[i - 1].cross
                row.rhs -= off * system[i - 1].rhs
            }
            guard let inverse = row.diagonal.inverse else { return nil }
            off = row.cross
            system[i].cross = inverse * row.cross
            system[i].rhs = inverse * row.rhs
        }
        var last = SIMD2<Double>(repeating: 0)
        for i in system.indices.reversed() {
            last = system[i].rhs - system[i].cross * last
            system[i].rhs = last
        }
        return system.map(\.rhs)
    }
}
