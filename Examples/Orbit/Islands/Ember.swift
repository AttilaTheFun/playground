import Foundation
import ShakerGeometry

extension IslandArt {
    mutating func ember() {
        tunnel()
        for (i, vent) in [Point2(-6.8, 1.1), [6.54, -2], [-2.1, -8.6], [3.18, -12.1],
                          [-4.6, -16.2], [2.61, 16.74], [-7.6, 12.7], [6.4, 9.2]].enumerated() {
            let s = site(vent.x, vent.y)
            caldera(s, size: i < 2 ? 1.42 : 1.05)
            guard !far else { continue }
            for j in 0..<(near ? 13 : 6) {
                let angle = Float(j) * 2.4
                let h = 0.8 + 0.43 * sin(angle * 3)
                let base = (s.origin + s.radial(angle) * (1.65 + h * 0.7)).normalized()
                let foot = IslandSite(base * radius, up: base, front: s.z)
                basalt(foot, height: h, width: h * 0.37)
            }
        }
        if !far {
            lava()
            geodes()
        }
    }

    private mutating func caldera(_ s: IslandSite, size: Float) {
        let h = size
        let cone: [(Float, Float, Int)] = [
            (-0.3, h * 1.34, 0), (h * 0.35, h * 1.13, 0x67384a),
            (h * 1.23, h * 0.68, 0x4d304a), (h * 1.54, h * 0.58, 0x803944),
            (h * 1.56, h * 0.43, 0xf45623), (h * 1.39, h * 0.36, 0xe72e23),
        ]
        lathe(s, cone, sides: near ? 14 : 8)
        lathe(s, [(h * 1.4, h * 0.38, 0), (h * 1.44, 0, 0xffb337)], sides: 8, glow: 0.91)
        guard !far else { return }
        for i in 0..<(near ? 18 : 5) {
            let angle = Float(i) * 2.39996
            let center = s.point(0, h * (1.62 + Float(i % 5) * 0.21), 0)
            let p = center + s.radial(angle) * (0.32 + sin(angle * 2) * 0.19)
            let width: Float = i % 4 == 0 ? 0.124 : 0.057
            let color = i % 3 == 0 ? 0xff6233 : 0xffdb62
            mesh.sphere(p, .init(repeating: width), tint(color), sides: 4, rings: 2, glow: 0.89)
        }
    }

    private mutating func basalt(_ s: IslandSite, height h: Float, width w: Float) {
        let base = s.moved(0, -0.12, 0)
        lathe(base, [(0, w, 0), (h * 0.82, w, 0x342942), (h, w * 0.87, 0x6d3e55),
                     (h, 0, 0xa34c43)], sides: 6)
    }

    /// The climbing route follows a great circle about +X. Preserve the
    /// same radii used in flight, even while the world spins beneath it.
    private mutating func tunnel() {
        let floor = radius, ceiling = radius + 3.8
        let count = near ? 36 : far ? 9 : 18
        func radial(_ i: Int) -> Vector3 {
            let angle = 0.82 + 1.10 * Float(i) / Float(count)
            return [0, cos(angle), sin(angle)]
        }
        let x = Vector3(1, 0, 0)
        let walls: [(Float, Float, Int)] = [
            (-2.4, -0.85, 0), (-2.4, 0.58, 0x552c43), (-2.4, 0.72, 0xff582f),
            (-2.4, 2.92, 0x4d3754), (-1.85, 3.8, 0x78364a), (1.85, 3.8, 0x322742),
            (2.4, 2.92, 0x78364a), (2.4, 0.72, 0x4d3754), (2.4, 0.58, 0xff582f),
            (2.4, -0.85, 0x552c43),
        ]
        let outside: [(Float, Float, Int)] = [
            (-3.99, -1.96, 0), (-3.92, 0.43, 0x44304a), (-3.76, 0.93, 0x864349),
            (-3.49, 2.79, 0x5a3652), (-1.87, 4.68, 0x6c3d4e), (1.87, 4.68, 0x6c3951),
            (3.49, 2.79, 0x913c40), (3.76, 0.93, 0x613242), (3.92, 0.43, 0x864349),
            (3.99, -1.96, 0x44304a),
        ]
        func wall(_ i: Int, _ j: Int) -> Vector3 {
            x * walls[j].0 + radial(i) * (floor + walls[j].1)
        }
        func outer(_ i: Int, _ j: Int) -> Vector3 {
            let t = Float(i) / Float(count) * 17.31 + Float(j) * 3.56
            let height = radius + outside[j].1 + 0.24 * cos(2.4 * t)
            let offset = 0.27 * sin(t)
            return x * (outside[j].0 + offset) + radial(i) * height
        }
        for j in 1..<walls.count {
            for i in [0, count] {
                let a = i == 0 ? j : j - 1
                let b = i == 0 ? j - 1 : j
                let p = wall(i, a), q = wall(i, b)
                let u = outer(i, a) - p, v = outer(i, b) - q
                var left = p, right = q
                // White-hot cut edges cool to rust on the outer face of the arch.
                for (t, color, glow): (Float, Int, Float) in [
                    (0.061, 0xfff3b1, 0.96), (0.175, 0xff8e24, 0.87),
                    (0.27, 0xe74a23, 0.64), (1.0, 0x914047, 0.02),
                ] {
                    let nextLeft = p + u * t, nextRight = q + v * t
                    mesh.quad(left, right, nextRight, nextLeft, tint(color), glow: glow)
                    left = nextLeft
                    right = nextRight
                }
            }
        }
        for i in 0..<count {
            let a = radial(i), b = radial(i + 1)
            for j in 1..<walls.count {
                let color = tint(walls[j].2)
                mesh.quad(wall(i, j - 1), wall(i, j), wall(i + 1, j), wall(i + 1, j - 1),
                          color, glow: j == 2 || j == 8 ? 0.84 : 0.19)
                mesh.quad(outer(i, j), outer(i, j - 1), outer(i + 1, j - 1), outer(i + 1, j),
                          tint(outside[j].2))
            }
            // Gilded inlay on the ceiling. Twin rails below follow the
            // actual sphere instead of forming a raised walkway.
            let band = (ceiling - 0.018)
            let u = a * band, v = b * band
            mesh.quad(u - 0.46 * x, u + 0.46 * x, v + 0.46 * x, v - 0.46 * x, tint(0x81404a), glow: 0.44)
            if far { continue }
            for sign: Float in [-1, 1] {
                let start = sign * 0.46 * x
                let end = sign * 0.56 * x
                mesh.quad(u + start, u + end, v + end, v + start, tint(0xffce71), glow: 0.93)
                let p = (a * radius + sign * x * 1.26).normalized() * (radius + 0.025)
                let q = (b * radius + sign * x * 1.26).normalized() * (radius + 0.025)
                mesh.quad(p, q, q + x * 0.08, p + x * 0.08, tint(0xff8c45), glow: 0.83)
                if i % (near ? 4 : 2) == 0 {
                    let inside = IslandSite(a * radius, up: a, front: cross(x, a))
                    let post = inside.moved(sign * 2.35, 0, 0)
                    pole(post.point(0, -0.58, 0), post.point(0, 2.88, 0), 0.21, 0.12, 0x25283d, 6)
                    block(post.moved(-sign * 0.11, 1.74, 0), [0.21, 0.49, 0.21], 0xffad5d, glow: 0.89)
                    pole(post.point(0, 2.76, 0), inside.point(sign * 1.85, 3.84, 0), 0.13, 0.12, 0x34304b)
                }
            }
            if i % (near ? 4 : 2) == 0 {
                let mid = (a + b).normalized() * (ceiling - 0.036)
                let arrow = cross(x, mid).normalized()
                for side: Float in [-1, 1] {
                    mesh.quad(mid + 0.15 * arrow, mid - 0.02 * arrow,
                              mid + side * 0.34 * x - 0.21 * arrow,
                              mid + side * 0.34 * x - 0.04 * arrow, tint(0xffdd91), glow: 0.94)
                }
            }
        }
        guard !far else { return }
        for end in [0, count] {
            let n = radial(end)
            let entrance = IslandSite(n * (radius + 4.19), up: n, front: cross(x, n) * (end == 0 ? -1 : 1))
            for step in -4...4 {
                let h: Float = step == 0 ? 0.81 : (abs(step) % 2 == 0 ? 0.34 : 0.52)
                let slab = entrance.moved(Float(step) * 0.35, h * 0.24, 0.023)
                block(slab, [0.234, h, 0.121], 0x432737)
                block(slab.moved(0, 0, 0.073), [0.12, h * 0.78, 0.036], 0xffba4f, glow: 0.87)
            }
            if near {
                for sign: Float in [-1, 1] {
                    for i in 0..<8 {
                        let h = Float(i) * 0.44 - 4.27
                        let rib = entrance.moved(sign * (3.21 - h * 0.041), h, 0.041)
                        block(rib, [0.56, 0.394, 0.24], i % 2 == 0 ? 0x602f41 : 0x80394a)
                        block(rib.moved(-sign * 0.15, 0, 0.135), [0.049, 0.24, 0.04], 0xff8540, glow: 0.51)
                    }
                }
            }
        }
        for i in 0...9 {
            let n = radial(i * count / 9)
            for sign: Float in [-1, 1] {
                let tilt = (n + x * (sign * 0.36)).normalized()
                let base = IslandSite(n * (radius + 2.81) + x * (sign * 2.89),
                                      up: tilt, front: cross(x, n))
                basalt(base, height: 1.17 + 0.53 * sin(Float(i) * 2.6), width: 0.59)
            }
        }
    }

    private mutating func lava() {
        let steps = near ? 80 : 36
        for channel in 0..<6 {
            let t = (0.56 + Float(channel % 3) * 0.37) * (channel < 3 ? -1 : 1)
            let phase = Float(channel) * 3.71
            func shoreline(_ j: Int, _ shift: Float) -> Vector3 {
                let angle = Float(j) * 2 * .pi / Float(steps)
                let meander = 0.137 * sin(angle * 6 + phase) + 0.049 * cos(angle * 19 + phase)
                let offset = 0.044 + 0.021 * sin(angle * 9)
                let s = site(radius * (t + meander + shift * offset), radius * angle)
                return s.y * (radius + 0.018)
            }
            var left = shoreline(0, -1), mid = shoreline(0, 0), right = shoreline(0, 1)
            for j in 1...steps {
                let a = shoreline(j, -1), b = shoreline(j, 0), c = shoreline(j, 1)
                mesh.quad(left, a, b, mid, tint(0xe53e23), glow: 0.78)
                mesh.quad(mid, b, c, right, tint(0xff8032), glow: 0.89)
                left = a
                mid = b
                right = c
            }
        }
    }
}
