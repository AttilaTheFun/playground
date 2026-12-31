import Foundation
import ShakerGeometry

extension OrbitMesh {
    /// A calf trails the leader around the reef. Each wing crest travels
    /// towards its tip while the tail follows the previous beat.
    mutating func mantas(_ frame: IslandSite, radius: Float, time: Float, amount: Float) {
        for calf in [false, true] {
            let phase = 8.32 - 0.53 * time + (calf ? 0.43 : 0)
            let arc = (calf ? 0.69 : 0.61) + 0.035 * sin(1.46 * phase)
            let radial = frame.radial(phase)
            let up = frame.y * cos(arc) + radial * sin(arc)
            let heading = cross(frame.y, radial)
            let size: Float = amount * (calf ? 0.69 : 1.13)
            let site = IslandSite(frame.origin + up * (radius + 0.046), up: up, front: heading)
            let beat = time * 3.72 - (calf ? 1.12 : 0)
            manta(site, size: size, beat: beat, calf: calf)

            // Two broken rings travel astern in the foam.
            for i in 0..<2 {
                let a = time * 0.77 + Float(i) * 0.5
                let t = a - floor(a)
                guard t > 0.04 && t < 0.96 else { continue }
                let position = site.origin - heading * ((0.32 + t) * size)
                let width = 0.048 * sin(.pi * t) * size
                let r = (0.21 + 0.49 * t) * size
                for sign: Float in [-1, 1] {
                    func point(_ i: Int, _ width: Float) -> Vector3 {
                        let angle = -0.77 + Float(i) * 0.37
                        let away = site.x * (sign * cos(angle)) + heading * sin(angle)
                        let n = (position - frame.origin + away * (r + width)).normalized()
                        return frame.origin + n * (radius + 0.039)
                    }
                    var a = point(0, 0), b = point(0, width)
                    for i in 1...4 {
                        let c = point(i, 0), d = point(i, width)
                        quad(a, b, d, c, tint(0xc8fff9), glow: 0.65)
                        a = c
                        b = d
                    }
                }
            }
        }
    }

    private mutating func manta(_ s: IslandSite, size: Float, beat: Float, calf: Bool) {
        func point(_ x: Float, _ y: Float, _ z: Float) -> Vector3 {
            s.point(x * size, y * size, z * size)
        }
        let ink = tint(calf ? 0x442890 : 0x192c68)
        let sky = tint(calf ? 0xffbb80 : 0x52edff)
        let saddle = point(0, 0.133, 0)
        let nose = point(0, 0.066, 0.44)
        let tail = point(0, 0.041, -0.46)
        let elbow = 0.073 + 0.042 * sin(beat)
        let wing = 0.07 + 0.16 * sin(beat - 1.01)
        for sign: Float in [-1, 1] {
            func side(_ x: Float, _ y: Float, _ z: Float) -> Vector3 {
                point(sign * x, y, z)
            }
            let mouth = side(0.185, 0.072, 0.415)
            let shoulder = side(0.44, elbow, 0.19)
            let fin = side(1.02, wing, -0.14)
            let hip = side(0.284, 0.042, -0.258)
            let fold = side(0.62, elbow, -0.082)
            let horn = side(0.187, 0.124, 0.62)
            tri(nose, mouth, saddle, ink, glow: 0.25)
            tri(saddle, mouth, shoulder, ink * 1.26, glow: 0.27)
            quad(saddle, shoulder, fold, hip, ink, glow: 0.26)
            tri(saddle, hip, tail, ink * 0.87)
            tri(shoulder, fin, fold, ink * 1.22, glow: 0.34)
            tri(hip, fold, fin, ink * 0.82, glow: 0.34)
            tri(mouth, horn, side(0.092, 0.07, 0.43), ink)
            let stripe = side(0.484, elbow + 0.011, 0.089)
            let inlay = side(0.27, 0.136, 0.24)
            tri(shoulder, fin, stripe, sky, glow: 0.62)
            quad(side(0.13, 0.113, 0.32), shoulder, stripe, inlay, sky, glow: 0.63)
            for i in 0...1 {
                let center = side(0.17 + Float(i) * 0.142, 0.134, 0.057 - Float(i) * 0.074)
                let x = s.x * (0.043 * size), z = s.z * (0.054 * size)
                quad(center - x, center + z, center + x, center - z, sky, glow: 0.69)
            }
        }
        let tip = point(0.185 * sin(beat - 1.2), 0.022, -1.21)
        let bend = point(0.132 * sin(beat - 0.2), 0.028, -0.81)
        let x = s.x * size
        quad(tail - 0.039 * x, tail + 0.039 * x, bend + 0.027 * x, bend - 0.027 * x, ink)
        tri(bend - 0.027 * x, bend + 0.027 * x, tip, ink)
    }
}
