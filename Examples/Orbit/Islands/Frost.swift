import Foundation
import ShakerGeometry

extension IslandArt {
    mutating func frost() {
        // The two sides of a frozen fjord. The open inlet on +Z leads over
        // the pole. Frost turns beneath the explorer during the approach.
        let banks: [(Float, Float, Float)] = [
            (-5.4, 6.7, 2.86), (4.96, 7.8, 2.17), (7.19, 2.5, 3.32),
            (-6.72, -3.21, 2.73), (-7.38, 2.17, 1.7), (5.4, -6.92, 2.58),
            (-5.9, -8.28, 3.14), (4.88, -11.73, 1.56), (3.1, 12.4, 2.56),
            (-2.83, 14.73, 1.87), (-0.2, -12.51, 2.51), (6.28, 16.4, 1.8),
            (-6.4, -14.23, 2.44), (-3.42, -11.4, 1.74), (0.93, 15.49, 1.84),
        ]
        for (i, bank) in banks.enumerated() {
            let s = site(bank.0, bank.1).turned(Float(i) * 2.4)
            let h = bank.2
            shade(s, width: h * 0.51, height: h)
            crystal(s, height: h, width: h * 0.214, hue: i)
            for j in 0..<(far ? 1 : near ? 6 : 3) {
                let flank = s.turned(Float(j) * 2.4)
                let v = flank.point(0, 0, h * (0.29 + 0.04 * Float(j))).normalized()
                let axis = (v + flank.z * (0.26 + 0.056 * Float(j))).normalized()
                let root = IslandSite(v * radius, up: axis, front: flank.z)
                let f = h * (0.66 - 0.08 * Float(j))
                crystal(root, height: f, width: 0.22 * f, hue: i + j + 1)
            }
        }
        glacier()
        guard !far else { return }
        for (i, pair) in [Point2(-6, 0), [-5.47, 3.32], [-5.14, 4.18], [-4.42, 5.08],
                          [5.38, 5.92], [5.54, 4.15], [5.87, -1.2], [-4.36, -5.42],
                          [5.31, -4.26], [5.65, -3.33], [4.46, -5.32], [-3.33, 10.74],
                          [-4, 11.6], [3.4, -14.1], [-3.5, -14.55], [-1.2, 12.9]].enumerated() {
            spruce(site(pair.x, pair.y), height: 1.6 + 0.41 * sin(Float(i) * 2.27))
        }
        for i in -7...8 {
            let z = Float(i) * 1.22
            snowflake(site(iceCenter(z), z), scale: i % 3 == 0 ? 0.42 : 0.24)
        }
        chalet(site(6.25, -2.62).turned(-1.14))
        chalet(site(-6.28, -4.55).turned(0.63))
        foxes()
        if near { iceFloes() }
    }

    private func iceCenter(_ z: Float) -> Float {
        0.64 * sin(z * 0.85) + 0.33 * sin(z * 0.49)
    }

    private mutating func glacier() {
        // Stepped banks of indigo ice around a glacial stream. The viewer
        // first sees this side from space, then follows the curve on foot.
        let samples = near ? 112 : far ? 28 : 56
        let profile: [(Float, Float, Int)] = far
            ? [(-1.1, 0.04, 0), (-0.67, 0.03, 0x86d5f6), (0.67, 0.03, 0x398ccb), (1.1, 0.04, 0x86d5f6)]
            : [(-1.38, 0.012, 0), (-1.06, 0.024, 0x9c9ede), (-0.93, 0.037, 0xe2efff),
               (-0.8, 0.016, 0x536dbf), (-0.57, 0.014, 0x6086d2), (-0.16, 0.012, 0x4295ce),
               (0.44, 0.011, 0x40b6d0), (0.86, 0.016, 0x84dce8), (0.95, 0.034, 0xd2efff),
               (1.23, 0.026, 0xb7d9fc), (1.4, 0.018, 0xa4bbf0)]
        func crossSection(_ j: Int) -> [Vector3] {
            let angle = Float(j) * .pi * 1.31 / Float(samples) - 1.84
            let z = angle * radius
            let width = 1.14 + 0.18 * cos(1.94 * z) + 0.12 * cos(3.53 * z)
            return profile.map { row in
                site(iceCenter(z) + width * row.0, z).y * (radius + row.1)
            }
        }
        var a = crossSection(0)
        for i in 1...samples {
            let b = crossSection(i)
            for j in 1..<profile.count {
                let t = 0.95 + 0.05 * sin(0.73 * Float(i + j))
                let color = tint(profile[j].2) * t
                mesh.quad(a[j - 1], b[j - 1], b[j], a[j], color, glow: 0.14)
            }
            a = b
        }
        let ridges: [(Float, Float, Float)] = [
            (-1.4, 10.8, 1.68), (1.87, 10.16, 1.29), (0.09, 12.1, 1.2),
            (-6.33, 1.22, 2.92), (6.34, -0.48, 2.21), (5.4, 3.61, 1.61),
            (-5.48, 4.47, 1.46), (4.31, 7.63, 1.31), (-6.2, -2.42, 1.68),
        ]
        for (i, ridge) in ridges.enumerated() {
            let base = site(ridge.0, ridge.1)
            let sign: Float = ridge.0 < 0 ? -1 : 1
            let count = far ? 1 : near ? 6 : 3
            for j in 0..<count {
                let offset = Float(j)
                let seat = site(ridge.0 + sign * 0.109 * offset, ridge.1 + sin(2.48 * offset) * 1.07)
                let tilt = i < 3 ? 0.18 : 0.05 - offset * 0.141
                let up = (seat.y - sign * tilt * seat.x).normalized()
                let height = ridge.2 * (1 - 0.133 * offset)
                let spire = IslandSite(seat.origin, up: up, front: base.z)
                crystal(spire, height: height, width: min(0.38, 0.23 * height), hue: i + j)
            }
            shade(base, width: 1.13, height: ridge.2)
        }
        if !far { drifts() }
    }

    private mutating func drifts() {
        for i in 0..<(near ? 68 : 23) {
            let n = Float(i)
            let side: Float = i % 2 == 0 ? -1 : 1
            let mid = 9.82 * sin(n * 4.38)
            let x = iceCenter(mid) + side * (2.36 + cos(n * 2.38))
            let size = 0.82 + 0.41 * cos(n * 1.94)
            let steps = near ? 10 : 4
            let c = tint(i % 3 == 0 ? 0x8495d9 : 0xdaeeff)
            func edge(_ j: Int) -> (Vector3, Vector3) {
                let t = 2 * Float(j) / Float(steps) - 1
                let z = mid + size * t
                let across = x + 0.4 * t + 0.32 * sin(n) * t * t
                let width = 0.012 + 0.084 * (1 - t * t)
                let height = radius + 0.038 + 0.01 * sin(n)
                return (site(across - width, z).y * height, site(across + width, z).y * height)
            }
            var a = edge(0)
            for j in 1...steps {
                let b = edge(j)
                mesh.quad(a.0, b.0, b.1, a.1, c, glow: 0.12)
                a = b
            }
        }
    }

    private mutating func crystal(_ s: IslandSite, height h: Float, width w: Float, hue: Int) {
        let blue = [0x4e76c8, 0x7051bb, 0x338fc8][hue % 3]
        let aqua = [0x93edff, 0xbfbaff, 0x5ff6f3][hue % 3]
        let base = s.point(0, -0.22, 0)
        let tip = s.point(-w * 0.26, h, w * 0.15)
        let sides = far ? 5 : 6
        let top = s.point(0, h * 0.74, 0)
        var a = s.x
        for i in 1...sides {
            let b = i == sides ? s.x : s.radial(Float(i) * 2 * .pi / Float(sides))
            let left = top + a * w
            let right = top + b * w
            let foot = base + a * (w * 0.81)
            let next = base + b * (w * 0.81)
            let normal = (a + b).normalized()
            let deep = tint(blue) * (i % 2 == 0 ? 1 : 0.72)
            let sky = tint(aqua) * (i % 3 == 0 ? 1 : 0.83)
            for p in [foot, left, next, left, right, next] {
                mesh.vertex(p, normal, (p == next || p == foot) ? deep : sky, glow: 0.14)
            }
            let cap = tint(i % 2 == 0 ? 0xeaffff : aqua)
            mesh.tri(left, tip, right, cap, glow: 0.22)
            if near && h > 0.82 {
                let edge = (a + b) * 0.005
                let start = left + edge
                let end = right + edge
                let shift = s.y * (h * 0.035)
                mesh.quad(start, end, end - shift, start - shift, tint(0xedfcff), glow: 0.49)
                let point = s.origin + (a * 0.79 + b * 0.16) * w + s.y * (h * 0.31)
                mesh.tri(start, start + (end - start) * 0.12, point, tint(0xd7faff), glow: 0.24)
            }
            a = b
        }
    }

    private mutating func spruce(_ s: IslandSite, height h: Float) {
        shade(s, width: h * 0.43, height: h)
        pole(s.point(0, -0.1, 0), s.point(0, h * 0.75, 0), 0.096, 0.048, 0x36345d, 5)
        for i in 0..<(near ? 3 : 2) {
            let tier = Float(i)
            let bottom = h * (0.19 + 0.19 * tier)
            let w = h * (0.32 - 0.063 * tier)
            lathe(s, [(bottom, 0, 0), (bottom - h * 0.04, w, 0x384d8b),
                      (bottom + h * 0.043, w * 0.91, 0x437b9e),
                      (bottom + h * 0.06, w * 0.954, 0x8bdcee),
                      (bottom + h * 0.45, 0, 0xe6ffff)], sides: near ? 9 : 6)
        }
    }

    private mutating func snowflake(_ s: IslandSite, scale: Float) {
        let center = s.point(0, 0.052, 0)
        for i in 0..<6 {
            let v = s.radial(Float(i) * .pi / 3)
            let side = cross(v, s.y) * scale
            let p = (center + v * scale * 0.72).normalized() * (radius + 0.052)
            let tip = (center + v * scale).normalized() * (radius + 0.052)
            let c = tint(0xffffff)
            mesh.quad(center + side * 0.08, p + side * 0.06, tip, p - side * 0.06, c, glow: 0.48)
            if near {
                for d: Float in [-1, 1] {
                    let twig = p + side * (d * 0.22)
                    mesh.tri(p, center + v * scale * 0.52, twig, c, glow: 0.52)
                }
            }
        }
    }

    private mutating func iceFloes() {
        for i in 1...240 {
            let angle = Float(i) * 2.39996
            let x = asin(Float(i) / 121 - 1) * radius
            let s = site(x, angle * radius).turned(angle)
            guard s.y.y < 0.28 || abs(x) > 1.17 else { continue }
            let w = 0.18 + 0.19 * (1 + sin(angle * 2.9))
            let color = i % 4 == 0 ? 0xbeeeff : 0xeffffb
            lathe(s, [(-0.09, w, 0), (0.023, 0.93 * w, 0x93d4f7),
                      (0.035, 0, color)], sides: 6)
        }
    }

    private mutating func chalet(_ s: IslandSite) {
        shade(s, width: 1.01, height: 1.68)
        block(s.moved(0, 0.47, 0), [1.31, 1.12, 1.01], 0x5b405f)
        for side: Float in [-1, 1] {
            let up = (s.x * side + s.y).normalized()
            let roof = IslandSite(s.point(0.43 * side, 1.27, 0), up: up, front: s.z)
            block(roof, [1.27, 0.15, 1.43], 0xc04742)
            block(roof.moved(0, 0.094, 0), [1.18, 0.14, 1.36], 0xe9ffff)
            let wall = s.turned(side == 1 ? 0 : .pi)
            mesh.tri(wall.point(-0.65, 1, 0.505), wall.point(0.65, 1, 0.505),
                     wall.point(0, 1.67, 0.505), tint(0x875163))
            for i: Float in [-1, 1] {
                block(wall.moved(i * 0.31, 0.63, 0.519), [0.33, 0.37, 0.046], 0xffb954, glow: 0.82)
                block(wall.moved(i * 0.31, 0.63, 0.55), [0.041, 0.39, 0.04], 0x653e51)
            }
        }
        block(s.moved(0.44, 1.43, -0.26), [0.23, 0.79, 0.25], 0x834457)
    }
}
