import Foundation
import ShakerGeometry

extension IslandArt {
    mutating func orchard() {
        // Keep the spine clear. Small trees overlap the feet of the two landmarks.
        let stands: [(Float, Float, Float)] = [
            (-4.2, -0.72, 2.75), (5.63, -1.07, 2.58), (-6.88, -2.15, 3.7),
            (7.31, -4.16, 3.16), (-3.42, -7.27, 2.14), (3.5, -7.85, 2.95),
            (5.15, 3.18, 3.25), (-5.23, 4.48, 3.4), (-7.42, 7.95, 2.3),
            (-3.4, 9.58, 2.94), (2.12, 10.29, 2.36), (6.2, 10.67, 3.75),
            (-7, -11.8, 2.9), (1.6, -13, 2.24), (7.6, -16.8, 3.63),
            (-5.78, -20.75, 3.24), (1.37, -23.6, 3.62), (3.4, -24.61, 1.94),
            (7.15, 26.06, 2.71), (-4.14, 22.76, 3.12), (-2.64, 21.23, 2.2),
            (-7.1, 15.55, 3.4), (3.63, 17.26, 2.71), (5.45, 18.28, 2.12),
            (10.6, -1.2, 2.82), (-10.36, 4.21, 3.25), (-10.7, -13.29, 2.32),
            (11.18, 20.16, 3.4), (-1.23, -17.64, 2.79), (6.71, -11.3, 2.52),
        ]
        for (i, stand) in stands.enumerated() {
            let s = site(stand.0, stand.1)
            let h = stand.2
            let narrow = i % 3 != 1
            let w = h * (narrow ? 0.212 : 0.352)
            let colors: (Int, Int)
            switch i % 5 {
            case 0: colors = (0x167167, 0x63cf8b)
            case 1: colors = (0x258962, 0xb1e851)
            case 2: colors = (0x224e60, 0x249c89)
            case 3: colors = (0x177769, 0x6bd99a)
            default: colors = (0x467433, 0xffb540)
            }
            if far {
                lathe(s, [(-0.1, 0.17, 0), (h * 0.54, w, colors.0), (h, 0, colors.1)], sides: 4)
                continue
            }
            shade(s, width: w + 0.4, height: h)
            pole(s.point(0, -0.12, 0), s.point(0, h * 0.72, 0), 0.12, 0.077, 0x69414a, 5)
            let crown = s.moved(0, h * 0.65, 0)
            lathe(crown, [(-h * 0.41, 0, 0), (-h * 0.34, 0.76 * w, 0x135c58),
                          (-h * 0.17, w, colors.0), (h * 0.07, w * (narrow ? 0.7 : 0.96), colors.1),
                          (h * 0.28, w * 0.43, colors.1), (h * 0.38, 0, colors.1)], sides: near ? 9 : 6)
            guard near, !narrow else { continue }
            for k in 0..<4 {
                let u = crown.radial(Float(k) * .pi / 2 + 0.5)
                let center = crown.origin + u * w * 0.74 + s.y * (k % 2 == 0 ? 0.34 : -0.26)
                mesh.sphere(center, .init(repeating: 0.48 * w), tint(k == 1 ? colors.0 : colors.1),
                            sides: 7, rings: 4)
                let fruit = center + u * w * 0.48
                mesh.sphere(fruit, .init(repeating: 0.125), tint(0xff633a), sides: 5, rings: 3)
            }
        }
    }

    mutating func blossoms() {
        let groups: [(Float, Float, Float)] = [
            (-2.91, 0.14, 1.21), (2.82, -1.12, 1.29), (-2.73, -4.21, 0.93),
            (3.12, -5.81, 1.34), (-3.08, 2.31, 1.62), (3.32, 3.14, 1.3),
            (-6.5, -5.9, 1.63), (3.4, 7.35, 1.44), (-1.91, -11.26, 1.32),
            (-3.1, 16, 1.65), (-7.5, 24, 1.13), (6.21, -21.47, 1.55),
        ]
        for (i, group) in groups.enumerated() {
            let s = site(group.0, group.1)
            let h = group.2
            let base = s.point(0, -0.09, 0)
            let center = s.point(-0.09, h, 0.12)
            shade(s, width: 0.33, height: h)
            pole(base, center, 0.045, 0.032, 0x328454, 5)
            let flower = IslandSite(center, up: (s.y * 0.75 + s.z).normalized(), front: s.z)
            let yellow = i % 2 == 0
            for k in 0..<10 {
                let v = flower.radial(Float(k) * .pi / 5)
                let side = cross(v, flower.y) * 0.095
                let q = center + v * 0.26 + flower.y * 0.05
                let tip = center + v * 0.435
                let petal = tint(yellow ? 0xffc338 : 0xfffae7)
                mesh.tri(center, q + side, tip, petal, glow: 0.13)
                mesh.tri(center, tip, q - side, petal, glow: 0.13)
            }
            mesh.sphere(center, .init(repeating: 0.143), tint(yellow ? 0xd5691e : 0xffbd22),
                        sides: near ? 8 : 5, rings: near ? 5 : 3, glow: 0.1)
            if near {
                for side: Float in [-1, 1] {
                    let stem = s.point(0, h * 0.25, 0.06)
                    let tip = s.point(0.41 * side, h * 0.66, 0.16)
                    let p = s.point(0.2 * side, h * 0.54, 0.02)
                    mesh.quad(stem, p, tip, p + s.z * 0.26, tint(0x82cd54))
                }
            }
        }
        if near {
            for (x,z): (Float, Float) in [(-2.65, -5.67), (3.29, -5.88), (-4.27, 3.13), (5.39, -9.21)] {
                dandelion(site(x, z))
            }
        }
        // The same patches survive a change in detail. No frame-dependent random choices.
        let colors = [0xffe062, 0xffefe8, 0xff9261, 0xb4a1ff, 0xfff7b5]
        for i in 0..<(near ? 500 : 110) {
            let t = Float(i) * 2.399963
            let along = sin(t * 1.23) * (i % 2 == 0 ? 8.7 : 28)
            let across = (i % 3 == 0 ? 8.2 : 3.64) * sin(t)
            guard abs(across) > 1.08 else { continue }
            let s = site(across, along)
            let scale = 0.16 + 0.06 * sin(t * 0.84)
            for j in 0..<(near ? 5 : 2) {
                let angle = t + Float(j) * 2.4
                let dir = s.radial(angle)
                let toe = s.origin + dir * 0.064 - s.y * 0.041
                let tip = toe + dir * scale * 0.8 + s.y * scale
                let side = cross(s.y, dir) * 0.061
                mesh.tri(toe + side, toe - side, tip, tint(j % 2 == 0 ? 0x73ce67 : 0xa6dc54))
            }
            if i % 3 != 1 {
                let center = s.point(0, scale * 0.79, 0)
                let c = tint(colors[i % colors.count])
                mesh.sphere(center, .init(repeating: scale * 0.46), c, sides: 4, rings: 2, glow: 0.24)
            }
        }
    }

    private mutating func dandelion(_ s: IslandSite) {
        let center = s.point(0.14, 1.78, 0)
        pole(s.point(0, -0.06, 0), center, 0.039, 0.026, 0x3e815b, 6)
        mesh.sphere(center, .init(repeating: 0.124), tint(0xe6a530), sides: 6, rings: 4)
        for i in 0..<38 {
            let y = Float(i) / 19 - 0.96
            let u = s.radial(Float(i) * 2.4) * sqrt(1 - y * y) + s.y * y
            let tip = center + u * 0.47
            pole(center, tip, 0.009, 0.006, 0xffefbf, 3, glow: 0.23)
            let x = cross(u, s.y).normalized() * 0.079
            let z = cross(x, u)
            mesh.quad(tip - x, tip + z, tip + x, tip - z, tint(0xfffeed), glow: 0.56)
        }
    }
}
