import Foundation
import ShakerGeometry

extension IslandArt {
    mutating func tide() {
        // Coral cays circle the equator, leaving open water around the landing buoy.
        let cays: [(Float, Float, Float)] = [
            (-8.4, 4.1, 1.56), (7.7, -5.6, 1.24), (4.6, 8.7, 1.32), (1.8, -10.6, 1.12),
            (-2.2, 14.8, 1.21), (6.7, -17, 1.45), (-6.9, -13, 1.3), (-2.74, -19, 0.87),
        ]
        for (i, c) in cays.enumerated() {
            let s = site(c.0, c.1).turned(Float(i) * 1.63)
            cay(s, width: c.2)
            if i == 0 {
                lighthouse(s.turned(1.2))
            } else {
                palm(s, scale: c.2)
                if !far && i % 2 == 1 {
                    palm(s.turned(.pi).moved(0, 0, 0.47), scale: c.2 * 0.68)
                }
            }
        }
        let fleet: [(Float, Float, Float)] = [
            (-3.4, 7.5, 0.71), (6.41, 4.36, -0.64), (-5.3, -7.1, 1.1),
            (4.1, 15.2, 0.14), (-9.14, -4.2, 1.3), (6.56, -11.7, 0.9),
        ]
        for (i, boat) in fleet.enumerated() {
            sailboat(site(boat.0, boat.1).turned(boat.2), accent: [0xf34e33, 0xffbc32, 0x22b893][i % 3])
        }
        flukes(site(0, 10.38).turned(0.43))
        if !far {
            lagoon()
            whitecaps()
        }
    }

    /// A shallow, scalloped reef around the arrival buoy. Vary the depth
    /// across the lip so it reads as shoals rather than a perfect target.
    private mutating func lagoon() {
        let depths: [(Float, Int)] = [
            (0.12, 0x1952a3), (0.2, 0x1882b6), (0.29, 0x0d9eba), (0.38, 0x32bfc1),
            (0.415, 0x50cdbc), (0.426, 0xb3edd7), (0.43, 0x3fc7c2), (0.49, 0x79dfc7),
            (0.54, 0x61d8c1), (0.61, 0x1bb3ba), (0.68, 0x24a2bc), (0.715, 0x3295c1),
            (0.754, 0x61cadd), (0.763, 0x1a8eb7), (0.81, 0x176aaf), (0.87, 0x195599),
        ]
        let sides = near ? 112 : 40
        typealias Paint = (n: Vector3, color: Vector3)
        func depth(_ i: Int) -> [Paint] {
            let a = Float(i % sides) * 2 * .pi / Float(sides)
            let flow = 0.102 * sin(3 * a) - 0.057 * cos(5 * a + 1.44) + 0.034 * sin(9 * a)
            let bank = 0.57 + 0.22 * sin(4 * a) + 0.16 * cos(a * 7)
            let edge = Vector3(cos(a), 0, sin(a))
            return depths.map { row in
                let t = row.0 + flow * sin(3.4 * row.0)
                let n = edge * sin(t) + Vector3(0, cos(t), 0)
                let weight = min((0.87 - row.0) * 12, 1) * bank
                let water = pigment(n)
                return (n, water + (tint(row.1) - water) * weight)
            }
        }
        var a = depth(0)
        for i in 1...sides {
            let b = depth(i)
            for j in 1..<depths.count {
                let p = a[j - 1], q = b[j - 1], r = b[j], s = a[j]
                for v in [p, q, r, p, r, s] {
                    mesh.vertex(v.n * (radius + 0.017), v.n, v.color, glow: 0.09)
                }
            }
            a = b
        }
        guard near else { return }
        for i in 0..<22 {
            let t = Float(i) * 2.39996
            let extent = 0.53 + 0.176 * sin(t * 3.7)
            let n = Vector3(cos(t) * sin(extent), cos(extent), sin(t) * sin(extent))
            let s = IslandSite(n * radius, up: n, front: [0, 0, 1])
            let w = 0.185 + 0.072 * cos(t * 4.12)
            let color = tint(i % 3 == 0 ? 0xfe9363 : 0xffcf83)
            let center = s.point(0, 0.042, 0)
            for j in 0..<5 {
                let v = s.radial(t + Float(j) * 2 * .pi / 5)
                let side = cross(v, n) * (w * 0.26)
                let tip = center + v * w - n * 0.015
                let elbow = center + v * (w * 0.33) - n * 0.012
                mesh.tri(center, elbow + side, tip, color * 0.82)
                mesh.tri(center, tip, elbow - side, color)
            }
        }
    }

    private mutating func cay(_ s: IslandSite, width: Float) {
        let levels: [(Float, Float, Int)] = far
            ? [(1.24, 0.055, 0), (0.8, 0.15, 0xffcf75), (0, 0.28, 0x87bf50)]
            : [(1.54, 0.018, 0), (1.32, 0.032, 0x37dfd0), (1.25, 0.037, 0xcffff0),
               (1.05, 0.048, 0x69e2d2), (0.98, 0.065, 0xfff2c5), (0.61, 0.18, 0xffc46d),
               (0.5, 0.215, 0xa5d944), (0, 0.26, 0x58bd6e)]
        let sides = near ? 24 : far ? 8 : 12
        func spoke(_ i: Int) -> Vector3 {
            let angle = Float(i % sides) * 2 * .pi / Float(sides)
            let arm = s.x * cos(angle) + s.z * (0.78 * sin(angle))
            return arm * width * (1 + 0.14 * sin(angle * 3) + 0.05 * sin(angle * 5))
        }
        func point(_ v: Vector3, _ j: Int) -> Vector3 {
            let level = levels[j]
            return (s.origin + level.0 * v).normalized() * (radius + level.1)
        }
        var a = spoke(0)
        for i in 1...sides {
            let b = spoke(i)
            for j in 1..<levels.count {
                let p = point(a, j - 1), q = point(a, j)
                let r = point(b, j), t = point(b, j - 1)
                let color = tint(levels[j].2)
                mesh.tri(p, q, t, color)
                if j + 1 < levels.count { mesh.tri(q, r, t, color) }
            }
            a = b
        }
    }

    private mutating func palm(_ s: IslandSite, scale h: Float) {
        let top = s.point(0.45 * h, 1.58 * h, 0)
        if far {
            pole(s.origin, top, 0.12, 0.07, 0x804242, 4)
        } else {
            var p = s.origin
            for i in 1...4 {
                let t = Float(i) / 4
                let q = s.point((0.8 - 0.35 * t) * h * t, 1.58 * h * t, 0)
                pole(p, q, 0.126 - t * 0.04, 0.105 - t * 0.04, 0xab653e, 5)
                p = q
            }
        }
        let leaves = near ? 10 : 6
        for i in 0..<leaves {
            let u = s.radial(Float(i) * 2 * .pi / Float(leaves))
            let width = cross(u, s.y) * 0.16 * h
            let peak = top + (u * 0.45 + s.y * 0.23) * h
            let tip = top + (u * 0.97 - s.y * (i % 2 == 0 ? 0.51 : 0.13)) * h
            let side = peak + width - s.y * 0.13
            let other = peak - width - s.y * 0.13
            let color = tint(i % 2 == 0 ? 0x34a46f : 0xafe63b)
            if far {
                mesh.quad(top, side, tip, other, color)
            } else {
                mesh.tri(top, side, peak, color)
                mesh.tri(top, peak, other, color)
                mesh.tri(side, tip, peak, color)
                mesh.tri(peak, tip, other, color * 0.8)
            }
        }
        if near {
            for i in 0..<3 {
                let c = top + s.radial(Float(i) * 2.1) * 0.16 - s.y * 0.12
                mesh.sphere(c, .init(repeating: 0.134), tint(0xf49424), sides: 6, rings: 4)
            }
        }
    }

    private mutating func lighthouse(_ s: IslandSite) {
        let red = 0xea4c30
        lathe(s, [(0, 0.81, 0), (0.43, 0.81, 0x385572), (1.18, 0.66, 0xfff8e1),
                  (1.9, 0.56, red), (2.58, 0.47, 0xfff8e1), (2.71, 0.78, 0x28435e),
                  (2.82, 0.77, 0xe04f2f), (2.82, 0.44, 0xffe2ac)], sides: far ? 7 : 14)
        lathe(s, [(2.8, 0.43, 0), (3.47, 0.43, 0xffd466)], sides: 8, glow: 0.82)
        lathe(s, [(3.42, 0.61, 0), (3.57, 0.62, 0x28516d), (3.95, 0, red)], sides: 10)
        guard !far else { return }
        for j in 0..<8 {
            let u = s.turned(Float(j) * .pi / 4)
            pole(u.point(0, 2.8, 0.43), u.point(0, 3.46, 0.43), 0.028, 0.029, 0x263751, 4)
            if j % 2 == 0 { block(u.moved(0, 2.18, 0.504), [0.15, 0.251, 0.073], 0x274056) }
            if near {
                let rail = u.point(0, 3.12, 0.75)
                pole(u.point(0, 2.77, 0.75), rail, 0.022, 0.021, 0x333d64, 4)
                pole(rail, u.turned(.pi / 4).point(0, 3.12, 0.75), 0.021, 0.021, 0x333d64, 4)
            }
        }
        pole(s.point(0, 3.84, 0), s.point(0, 4.57, 0), 0.048, 0.028, 0x385572)
        mesh.tri(s.point(0, 4.53, 0), s.point(0, 4.23, 0), s.point(0.67, 4.34, 0), tint(0xffcf45))
    }

    private mutating func sailboat(_ s: IslandSite, accent: Int) {
        shade(s, width: 0.77, height: 1.7)
        let bow = s.point(1.14, 0.45, 0)
        let stern = s.point(-0.97, 0.39, 0)
        let head = s.point(-0.19, 2.33, 0)
        for side: Float in [-1, 1] {
            let rim = s.point(-0.34, 0.31, side * 0.41)
            let keel = s.point(-0.37, -0.12, side * 0.26)
            mesh.tri(stern, rim, bow, tint(0xffcc7d))
            mesh.tri(stern, keel, rim, tint(0xa73838))
            mesh.tri(bow, rim, keel, tint(0xaf4632))
            mesh.tri(bow, keel, s.point(0.52, -0.08, 0), tint(0x6b3642))
            if !far {
                pole(bow, rim, 0.038, 0.038, 0xfff7e0, 5)
                pole(stern, rim, 0.038, 0.038, 0xfff7e0, 5)
                let wake = s.point(-1.78, -0.21, side * 0.84)
                mesh.tri(s.point(0.82, -0.024, 0), wake, s.point(-0.94, -0.02, side * 0.69), tint(0xbafff5))
            }
        }
        pole(s.point(-0.19, 0.26, 0), head, 0.046, 0.029, 0x64434c, 5)
        let clew = s.point(0.96, 0.62, 0)
        let tack = s.point(-0.11, 0.53, 0)
        let center = s.point(0.19, 1.16, 0.21)
        mesh.tri(tack, clew, center, tint(accent))
        mesh.tri(clew, head, center, tint(0xfff3d4))
        mesh.tri(head, tack, center, tint(0xfffbee))
        mesh.tri(s.point(-0.95, 0.67, 0), s.point(-0.26, 0.56, 0), s.point(-0.25, 1.99, 0), tint(accent))
        mesh.tri(head, s.point(-0.19, 2.06, 0), s.point(0.37, 2.18, 0.02), tint(accent), glow: 0.21)
    }

    // The whale has just dived. A pair of raised flukes slips through its wake.
    private mutating func flukes(_ s: IslandSite) {
        let stem = s.point(0, 1.02, -0.2)
        pole(s.point(0, -0.14, 0.43), stem, 0.46, 0.19, 0x234775, 8)
        for side: Float in [-1, 1] {
            let tip = s.point(1.56 * side, 1.85, -0.31)
            let crest = s.point(0.74 * side, 1.73, -0.08)
            let trailing = s.point(0.88 * side, 1.07, -0.47)
            let center = s.point(0.82 * side, 1.36, -0.08)
            mesh.tri(stem, center, crest, tint(0x386592))
            mesh.tri(crest, center, tip, tint(0x4e8bad))
            mesh.tri(tip, center, trailing, tint(0x306292))
            mesh.tri(trailing, center, stem, tint(0x355487))
        }
        guard !far else { return }
        for i in 0..<(near ? 43 : 16) {
            let t = Float(i) * 2.4
            let p = s.origin + s.radial(t) * (0.48 + 0.033 * Float(i))
            let size = 0.103 + 0.056 * sin(3 * t)
            let h = i < 13 ? 0.56 + 0.31 * cos(t) : 0.038
            mesh.sphere(p.normalized() * (radius + h), .init(repeating: size),
                        tint(0xdbffff), sides: 5, rings: near ? 4 : 2, glow: 0.34)
        }
    }

    private mutating func whitecaps() {
        for i in 1...260 {
            let n = Float(i)
            let s = site(asin(n / 131 - 1) * radius, n * 2.39996 * radius)
            let w = 0.5 + 0.26 * sin(n * 2.1)
            let length = near ? 6 : 2
            let color = tint(i % 3 == 0 ? 0xd8ffff : 0x61e3e6)
            func point(_ j: Int) -> Vector3 {
                let t = Float(j) * 2 / Float(length) - 1
                return s.point(w * t, 0, t * t * 0.16).normalized() * (radius + 0.034)
            }
            var a = point(0)
            for j in 1...length {
                let b = point(j)
                let drop = 0.034 * s.z
                mesh.quad(a, a + drop, b + drop, b, color, glow: 0.21)
                a = b
            }
        }
    }
}
