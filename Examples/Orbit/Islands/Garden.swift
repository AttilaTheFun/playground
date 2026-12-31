import Foundation
import ShakerGeometry

extension IslandSite {
    static func birdhouse(radius: Float) -> Self {
        Self(2.4, -3.49, radius: radius).turned(-0.41)
    }
}

extension IslandArt {
    mutating func birdhouse() {
        let s = IslandSite.birdhouse(radius: radius)
        shade(s, width: 0.57, height: 1.84)
        let brass = 0xffb451
        lathe(s, [(-0.12, 0.14, 0), (0.1, 0.13, 0x244f5d), (0.15, 0.09, brass),
                  (0.61, 0.075, 0x226471), (0.72, 0.26, brass)], sides: 8)
        block(s.moved(0, 0.755, 0), [0.87, 0.105, 0.74], 0xe78333)
        block(s.moved(0, 1.063, 0), [0.686, 0.54, 0.58], 0x26a59f)
        block(s.moved(0, 1.061, 0.29), [0.679, 0.542, 0.032], 0xfff6c3)
        for sign: Float in [-1, 1] {
            let depth = 0.307 * sign
            mesh.tri(s.point(-0.34, 1.33, depth), s.point(0.34, 1.33, depth),
                     s.point(0, 1.671, depth), tint(0xffdd95), glow: 0.24)
            let normal = (s.y + sign * s.x).normalized()
            let roof = IslandSite(s.point(sign * 0.237, 1.484, 0), up: normal, front: s.z)
            block(roof, [0.69, 0.122, 0.858], 0xe3433e, glow: 0.19)
            block(roof.moved(0, 0, 0.423), [0.72, 0.082, 0.04], brass, glow: 0.36)
            if near {
                for j in -1...1 {
                    block(roof.moved(0, 0.061, 0.244 * Float(j)), [0.683, 0.022, 0.026], 0xff7842)
                }
            }
        }
        let opening = IslandSite(s.point(0, 1.17, 0.31), up: s.z, front: s.y)
        lathe(opening, [(0, 0.168, 0), (0.034, 0.164, 0xd47932), (0.052, 0.138, brass),
                       (0.049, 0.108, 0x145861), (0.046, 0, 0x172344)], sides: near ? 16 : 9)
        pole(s.point(0, 0.918, 0.3), s.point(0, 0.918, 0.589), 0.052, 0.044, 0x197989)
        pole(s.point(0, 1.71, 0), s.point(0, 2.35, 0), 0.028, 0.022, 0x643745)
        mesh.sphere(s.point(0, 2.35, 0), .init(repeating: 0.067), tint(brass), sides: 7, rings: 4)
    }
}

extension OrbitMesh {
    mutating func garden(_ frame: IslandSite, radius: Float, time: Float, amount: Float) {
        let house = frame.placing(.birdhouse(radius: radius))
        let direction = -house.x * 0.78 - house.z * 0.625
        let wind = cross(direction, house.y)
        func flag(_ i: Int, _ side: Float) -> Vector3 {
            let t = Float(i) / 8
            let rise = side * 0.14 * (1 - 0.79 * t) - 0.047 * t
            let wave = sin(time * 4.86 - t * 7.6) * 0.118 * t
            return house.point(0, 2.147 + rise * amount, 0) + (direction * (0.97 * t) + wind * wave) * amount
        }
        var a = flag(0, 1), b = flag(0, -1)
        for i in 1...8 {
            let c = flag(i, 1), d = flag(i, -1)
            let dye = tint((3...4).contains(i) ? 0xfff3ae : 0xff4e3d)
            quad(a, b, d, c, dye, glow: 0.39)
            a = c
            b = d
        }
        for i in 0..<4 {
            let side: Float = i.isMultiple(of: 2) ? -1 : 1
            let phase = time * 1.37 + 1.61 * Float(i)
            let h = 1.09 + 0.61 * sin(phase * 1.64) + 0.12 * cos(phase * 3.81)
            let x = side * (2.38 + 0.53 * cos(phase))
            let z = (side < 0 ? -0.24 : -1.65) + 0.72 * sin(phase)
            let flower = frame.placing(IslandSite(x, z, radius: radius))
            let axis = (flower.y + 0.43 * sin(phase * 1.71) * flower.x).normalized()
            let seat = IslandSite(flower.point(0, h, 0), up: axis, front: flower.z)
            let ink = i < 2 ? 0xff9746 : 0x6ae4ff
            insect(seat, size: amount * 0.205, beat: phase * 7.42, pigment: ink)
        }
    }

    /// Hinged wings with a dark outer margin, paired lower lobes and eyespots.
    mutating func insect(_ s: IslandSite, size: Float, beat: Float, pigment: Int) {
        let lift = 0.42 + 0.70 * sin(beat)
        let x = s.x * (size * cos(lift)), y = s.y * size, z = s.z * (size * sin(lift))
        let p = s.origin
        let ink = tint(0x39204e), velvet = tint(pigment)
        let light = tint(0xfff7b0)
        for sign: Float in [-1, 1] {
            let wing = x * sign + z
            let top = p + 0.65 * y
            let tip = top + wing
            let notch = p + 0.57 * wing
            let lower = p - y * 0.64 + wing * 0.55
            let shoulder = p + 0.18 * y
            let waist = p - 0.26 * y
            // Join the panes at their edges. Both faces show their color
            // when we pass the insect or turn upside down in the arch.
            let base = top + 0.48 * wing
            let a = base - 0.088 * y
            let b = tip - wing * 0.15 - y * 0.082
            let c = notch - wing * 0.063
            quad(base, tip, b, a, ink)
            quad(tip, notch, c, b, ink)
            quad(shoulder, a, b, c, velvet, glow: 0.67)
            tri(shoulder, c, lower, velvet * 0.92, glow: 0.58)
            tri(shoulder, lower, waist, ink)
            tri(c, notch, lower, ink)
            let spot = p + wing * 0.56 + y * 0.38 + s.z * (0.014 * size)
            tri(spot + y * 0.11, spot + wing * 0.118, spot - 0.14 * y, light, glow: 0.92)
            tri(shoulder, p + x * (sign * 0.106), p - 0.42 * y, ink)
        }
    }
}
