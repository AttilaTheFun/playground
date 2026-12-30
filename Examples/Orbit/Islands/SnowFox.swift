import Foundation
import ShakerGeometry

extension IslandSite {
    static func tracks(_ step: Int, radius: Float) -> Self {
        let t = Float(step) / 5
        let side: Float = step.isMultiple(of: 2) ? 0.09 : -0.09
        return Self(1.43 + 1.73 * t + side, 2.93 + 1.43 * t - side, radius: radius).turned(0.81)
    }
}

extension IslandArt {
    mutating func foxes() {
        // Perch the family above the right-hand bank. Their footprints can
        // cross the open landing cap, but never rise above the ice drifts.
        let close = near
        let den = site(4.5, 4.32).turned(-0.23)
        let edge = site(3.56, 4.82).turned(0.02)
        shade(den, width: 0.71, height: 0.77)
        shade(edge, width: 0.31, height: 0.47)
        figure(at: den, scale: 1.02) { $0.snowFox(kit: false, close: close) }
        figure(at: edge, scale: 0.7) { $0.snowFox(kit: true, close: close) }
        guard close else { return }
        for step in 0..<6 {
            let s = IslandSite.tracks(step, radius: radius).moved(0, 0.048, 0)
            figure(at: s, scale: 1) { mesh in
                mesh.sphere(.zero, [0.085, 0.006, 0.07], tint(0x3868b8), sides: 7, rings: 2)
                for toe in -1...1 {
                    let a = Float(toe) * 0.79
                    mesh.sphere([sin(a) * 0.111, 0, cos(a) * 0.105], [0.034, 0.006, 0.036],
                                tint(0x3868b8), sides: 6, rings: 2)
                }
            }
        }
    }
}

extension OrbitMesh {
    mutating func foxTracks(_ frame: IslandSite, radius: Float, time: Float, amount: Float) {
        for i in 0..<6 {
            let pulse = max(0, cos(time * 3.7 - Float(i) * 0.71))
            let size = pulse * pulse * pulse * amount * 0.092
            guard size > 0.003 else { continue }
            let s = frame.placing(.tracks(i, radius: radius))
            let p = s.point(0.054, 0.066, 0.013)
            let x = s.x * size, y = s.z * size
            let ice = tint(0xdeffff)
            quad(p - x * 0.2, p + y, p + x * 0.2, p - y, ice, glow: 1)
            quad(p - x, p + y * 0.2, p + x, p - y * 0.2, ice, glow: 1)
        }
    }
}

private extension OrbitMesh {
    mutating func snowFox(kit: Bool, close: Bool) {
        let dark = tint(0x222453)
        let fur = tint(kit ? 0xffede1 : 0xfff8f0)
        let sides = close ? 12 : 7
        let rings = close ? 7 : 4
        let chin: Float = kit ? 0.75 : 0.59
        let cheek: Float = kit ? -0.06 : -0.21
        func face(_ x: Float, _ y: Float, _ z: Float) -> Vector3 {
            [cheek + x, chin + 0.96 * y + 0.28 * z, 0.075 + 0.96 * z - 0.28 * y]
        }

        let size: Vector3 = kit ? [0.36, 0.46, 0.37] : [0.55, 0.35, 0.4]
        sphere([kit ? -0.02 : 0.11, size.y - 0.025, kit ? 0.032 : -0.057], size, tint(kit ? 0x427797 : 0xc6cefa), sides: sides, rings: rings)
        if !kit { brushTail(close: close) }
        let scarf = tint(kit ? 0x0099a3 : 0xea454c)
        sphere([cheek, chin - 0.18, 0.065], [0.34, 0.13, 0.36], scarf, sides: sides, rings: 4, glow: 0.23)
        sphere([cheek, chin, 0.075], [0.41, 0.325, 0.33], fur, sides: sides + 2, rings: rings, glow: 0.12)
        sphere(face(0, -0.071, 0.288), [0.185, 0.112, 0.142], tint(0xfffbf8), sides: sides, rings: 4)
        sphere(face(0, -0.052, 0.419), [0.064, 0.046, 0.04], dark, sides: 7, rings: 4)
        for sign: Float in [-1, 1] {
            let base = face(sign * 0.09, 0.22, 0.04)
            let outer = face(sign * 0.39, 0.08, -0.015)
            let tip = face(sign * 0.352, 0.58, -0.052)
            let back = face(sign * 0.215, 0.11, -0.219)
            let inner = face(sign * 0.19, 0.229, 0.066)
            let edge = face(sign * 0.351, 0.143, 0.034)
            let peak = face(sign * 0.32, 0.455, 0.011)
            let white = tint(0xfff6ee)
            tri(base, outer, tip, white, glow: 0.44)
            tri(outer, back, tip, tint(0xbdc0f1))
            tri(back, base, tip, tint(0xdde8ff))
            tri(inner, edge, peak, tint(0xf38b83), glow: 0.61)
            if kit {
                sphere(face(sign * 0.157, 0.012, 0.3), [0.044, 0.06, 0.036], dark, sides: 6, rings: 4)
                sphere([sign * 0.139, 0.23, 0.274], [0.105, 0.219, 0.12], tint(0xf6d0b5), sides: 7, rings: 4)
                sphere([sign * 0.139, 0.087, 0.273], [0.128, 0.105, 0.182], fur, sides: 7, rings: 4)
                if close {
                    sphere(face(sign * 0.155, 0.042, 0.329), .init(repeating: 0.016), white, sides: 5, rings: 3, glow: 1)
                }
            } else {
                let mid = face(sign * 0.185, -0.005, 0.303)
                tube(face(sign * 0.105, 0.026, 0.328), mid, 0.012, 0.019, dark, sides: 5)
                tube(mid, face(sign * 0.25, 0.036, 0.264), 0.019, 0.009, dark, sides: 5)
            }
        }
    }

    /// The winter coat wraps round to the nose, ending in a white tip.
    private mutating func brushTail(close: Bool) {
        let count = close ? 13 : 7
        let sides = close ? 9 : 6
        func section(_ i: Int) -> [Vector3] {
            let t = Float(i) / Float(count)
            let a = -0.82 + t * 3.32
            let center = Vector3(0.1 + 0.51 * cos(a), 0.24 + 0.068 * cos(6 * t), 0.46 * sin(a))
            let radius = (0.03 + 0.194 * sin(.pi * t)) * (1.18 - 0.39 * t)
            let radial = Vector3(cos(a), 0, sin(a))
            return (0..<sides).map {
                let angle = Float($0) * 2 * .pi / Float(sides)
                return center + (radial * cos(angle) + Vector3(0, sin(angle), 0)) * radius
            }
        }
        var a = section(0)
        for i in 1...count {
            let b = section(i)
            let fur = tint(i * 4 > count * 3 ? 0xfffcf6 : i * 2 < count ? 0xb6b6ed : 0xd1dcff)
            for j in 0..<sides {
                let k = (j + 1) % sides
                quad(a[j], a[k], b[k], b[j], fur)
            }
            a = b
        }
    }
}
