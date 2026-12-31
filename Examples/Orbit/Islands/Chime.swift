import Foundation
import ShakerGeometry

extension IslandArt {
    mutating func chime() {
        // A working space around the north pole for the time bubble.
        // All of the dial inlay sits within a few centimetres of the sphere.
        clockFace()
        for j in 0..<4 {
            let a = Float(j) * .pi / 2 + 0.38
            belfry(.tower(j, radius: radius))
            if !far {
                let setting = polar(a + .pi / 4, 1.38)
                orrery(setting)
            }
        }
        if !far {
            for i in 0..<8 {
                gear(polar(Float(i) * .pi / 4 + 0.11, 2.35), teeth: i % 2 == 0 ? 12 : 9)
            }
            hourglass(polar(0, .pi))
        }
    }

    private func polar(_ a: Float, _ angle: Float) -> IslandSite {
        let direction = Vector3(sin(a), 0, -cos(a))
        let up = Vector3(0, 1, 0)
        let n = up * cos(angle) + direction * sin(angle)
        let front = direction * cos(angle) - up * sin(angle)
        return IslandSite(n * radius, up: n, front: front)
    }

    private mutating func clockFace() {
        let ticks = far ? 24 : near ? 120 : 60
        let rows: [(Float, Float, Int)] = far
            ? [(0.57, 0.061, 0), (0.71, 0.066, 0x784174), (0.76, 0.056, 0xfcc05b)]
            : [(0.293, 0.032, 0), (0.31, 0.032, 0xf8b050), (0.325, 0.028, 0x60365e),
               (0.563, 0.026, 0x333172), (0.596, 0.034, 0xfecb6b),
               (0.765, 0.046, 0x492658), (0.793, 0.057, 0xfec064),
               (0.86, 0.041, 0xaa664d), (0.87, 0.027, 0xffdb81)]
        func point(_ a: Float, _ row: Int) -> Vector3 {
            polar(a, rows[row].0).y * (radius + rows[row].1)
        }
        for i in 0..<ticks {
            let a = Float(i) * 2 * .pi / Float(ticks)
            let b = Float((i + 1) % ticks) * 2 * .pi / Float(ticks)
            for j in 1..<rows.count {
                let c = tint(rows[j].2)
                mesh.quad(point(a, j - 1), point(b, j - 1), point(b, j), point(a, j), c, glow: 0.13)
            }
        }
        guard !far else { return }
        for tick in 0..<60 {
            let a = Float(tick) * .pi / 30
            let hour = tick % 5 == 0
            let s = polar(a, hour ? 0.66 : 0.738)
            let w: Float = hour ? 0.107 : 0.037
            let h: Float = hour ? 0.38 : 0.105
            mesh.quad(s.point(0, 0.059, -h), s.point(-w, 0.062, 0), s.point(0, 0.059, h),
                      s.point(w, 0.062, 0), tint(hour ? 0xffdc80 : 0xf3a449), glow: 0.34)
            if hour {
                let jewel = polar(a, 0.82)
                mesh.sphere(jewel.point(0, 0.046, 0), .init(repeating: 0.115),
                            tint(tick % 15 == 0 ? 0xff7150 : 0x74f1ed), sides: 6, rings: 3, glow: 0.58)
            }
        }
        guard near else { return }
        // Roman hour marks cut directly from strips of brass.
        let numerals = ["XII", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI"]
        for (i, numeral) in numerals.enumerated() {
            let s = polar(Float(i) * .pi / 6, 0.471)
            var x = -Float(numeral.count - 1) * 0.098
            for letter in numeral {
                func line(_ start: Float, _ end: Float) {
                    let p = s.point(x + start, 0.043, -0.221)
                    let q = s.point(x + end, 0.043, 0.221)
                    pole(p, q, 0.027, 0.027, 0xffdf95, 4, glow: 0.36)
                }
                if letter == "I" { line(0, 0) }
                if letter == "V" {
                    line(0, 0.081)
                    line(0, -0.081)
                }
                if letter == "X" {
                    line(-0.084, 0.084)
                    line(0.084, -0.084)
                }
                x += 0.196
            }
        }
    }

    private mutating func belfry(_ s: IslandSite) {
        let sides = far ? 6 : near ? 14 : 8
        if far {
            lathe(s, [(-0.21, 0.96, 0), (1.59, 0.67, 0x96435a), (2.88, 0.82, 0xffc65e),
                      (4.17, 0, 0x36679b)], sides: sides)
            return
        }
        shade(s, width: 1.2, height: 4)
        lathe(s, [(-0.19, 1.02, 0), (0.17, 1.02, 0xce7550), (0.41, 0.87, 0xffbc67),
                  (1.41, 0.74, 0x3b3574), (1.58, 0.93, 0xed8f39), (1.69, 0.97, 0xffda78),
                  (1.69, 0, 0xa26052)], sides: sides)
        clockCase(s)
        for i in 0..<6 {
            let f = s.turned(Float(i) * .pi / 3)
            pole(f.point(0, 1.63, 0.793), f.point(0, 3.05, 0.793), 0.071, 0.061, 0xffcc72, 5)
            if near && i != 0 {
                block(f.moved(0, 0.91, 0.786), [0.31, 0.56, 0.131], 0x2a2459)
                block(f.moved(0, 0.93, 0.862), [0.204, 0.407, 0.048], 0x80e8eb, glow: 0.57)
            }
        }
        let bell = s.moved(0, 1.98, 0)
        lathe(bell, [(0.35, 0.19, 0), (0, 0.57, 0xaf522b), (0.04, 0.65, 0xffbb43),
                     (0.15, 0.65, 0xffdf70), (0.37, 0.43, 0xff9d34),
                     (0.79, 0.34, 0xffbf50), (0.91, 0, 0xffeb94)], sides: sides, glow: 0.24)
        pole(bell.origin, bell.point(0, 1.12, 0), 0.053, 0.064, 0xd97941, 5)
        mesh.sphere(bell.origin, .init(repeating: 0.147), tint(0xff7c3e), sides: 6, rings: 3, glow: 0.26)
        lathe(s, [(2.94, 0, 0), (3, 1.02, 0x883d4a), (3.12, 1, 0xffbd4a),
                  (3.41, 0.62, 0x367d98), (3.71, 0.34, 0x40a4b4), (4.17, 0, 0xffc857)], sides: sides)
    }

    private mutating func gear(_ s: IslandSite, teeth: Int) {
        let count = near ? teeth * 4 : teeth * 2
        let w = teeth == 12 ? Float(1.38) : 1.11
        func rim(_ i: Int) -> (Vector3, Vector3, Vector3) {
            let v = s.radial(Float(i % count) * 2 * .pi / Float(count))
            let extent: Float = i % 4 < 2 ? 1 : 0.84
            return (s.origin + s.y * 0.082 + v * w * 0.64,
                    s.origin + s.y * 0.082 + v * w * extent, s.origin - s.y * 0.26 + v * w * extent)
        }
        var a = rim(0)
        for j in 1...count {
            let b = rim(j)
            mesh.quad(a.0, b.0, b.1, a.1, tint(0xffcd6d), glow: 0.11)
            if near { mesh.quad(a.1, b.1, b.2, a.2, tint(0x9e5034)) }
            a = b
        }
        pole(s.origin, s.point(0, 0.2, 0), w * 0.23, w * 0.19, 0xc48652, 7)
        if near {
            for i in 0..<3 {
                let q = s.turned(Float(i) * .pi / 3).moved(0, 0.045, 0)
                block(q, [0.127, 0.063, w * 1.37], 0xe6a452)
            }
        }
    }

    private mutating func orrery(_ s: IslandSite) {
        pole(s.origin, s.point(0, 1.3, 0), 0.32, 0.048, 0xffaf4f)
        let center = s.point(0, 1.36, 0)
        mesh.sphere(center, .init(repeating: 0.32), tint(0xffd474), sides: 8, rings: 5, glow: 0.6)
        for i in 0..<(near ? 3 : 1) {
            let ring = s.turned(Float(i) * .pi / 3)
            let up = (ring.y + ring.z * 0.4).normalized()
            let w = 0.85 + 0.102 * Float(i)
            let steps = near ? 28 : 14
            var last = center + ring.x * w
            for j in 1...steps {
                let angle = Float(j % steps) * 2 * .pi / Float(steps)
                let p = center + (cos(angle) * ring.x + sin(angle) * up) * w
                pole(last, p, 0.026, 0.026, 0xffbf56, 4, glow: 0.25)
                if j == 3 {
                    mesh.sphere(p, .init(repeating: 0.137), tint(0x6ce3e0), sides: 6, rings: 3)
                }
                last = p
            }
        }
    }

    private mutating func hourglass(_ s: IslandSite) {
        let steps = near ? 16 : 8
        for height: Float in [0.07, 3.17] {
            pole(s.point(0, height - 0.15, 0), s.point(0, height + 0.13, 0), 1.3, 1.3, 0xdf8546, steps)
            pole(s.point(0, height + 0.09, 0), s.point(0, height + 0.19, 0), 1.24, 1.21, 0xffcf75, steps)
        }
        for i in 0..<6 {
            let f = s.turned(Float(i) * .pi / 3)
            pole(f.point(1.12, 0.2, 0), f.point(1.12, 3.1, 0), 0.057, 0.057, 0xffb454)
        }
        lathe(s, [(0.21, 0.91, 0), (0.56, 0.78, 0xffb63f), (1.03, 0, 0xffdf5b)], sides: steps, glow: 0.41)
        pole(s.point(0, 0.93, 0), s.point(0, 1.62, 0), 0.023, 0.032, 0xffda7f, 6, glow: 0.86)
        lathe(s, [(1.59, 0.04, 0), (2.36, 0.65, 0xffcd51), (2.37, 0, 0xffef82)], sides: steps, glow: 0.41)
        for i in 0..<9 {
            let f = s.turned(Float(i) * 0.6981317)
            let neck = f.point(0.09, 1.61, 0)
            pole(f.point(0.99, 0.21, 0), neck, 0.019, 0.019, 0x8be6ec, 3)
            pole(neck, f.point(0.99, 3.11, 0), 0.019, 0.019, 0x8fe8ee, 3)
        }
    }
}
