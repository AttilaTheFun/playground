import Foundation
import ShakerGeometry

extension IslandSite {
    static func tower(_ quarter: Int, radius: Float) -> Self {
        let angle = 0.38 + Float(quarter) * .pi / 2
        let north = Vector3(0, 1, 0)
        let outside = Vector3(sin(angle), 0, -cos(angle))
        let n = north * cos(1.31) + outside * sin(1.31)
        return IslandSite(n * radius, up: n, front: north)
    }
}

extension IslandArt {
    /// A recessed enamel case below each bell. The moving brass bob and
    /// rod share a pivot above the sapphire backplate.
    mutating func clockCase(_ s: IslandSite) {
        block(s.moved(0, 0.945, 0.836), [0.92, 1.09, 0.072], 0x22224d)
        for side: Float in [-1, 1] {
            block(s.moved(side * 0.455, 0.943, 0.866), [0.052, 1.13, 0.09], 0xffac3e)
        }
        block(s.moved(0, 0.423, 0.873), [1.01, 0.066, 0.14], 0xffce5e)
        let mount = IslandSite(s.point(0, 1.378, 0.874), up: s.z, front: s.y)
        lathe(mount, [(0, 0.153, 0), (0.06, 0.139, 0xec8535), (0.067, 0, 0xffdc7d)], sides: 8, glow: 0.31)
        if near {
            for i in -3...3 {
                let rise: Float = i.isMultiple(of: 3) ? 0.129 : 0.069
                block(s.moved(Float(i) * 0.113, 0.523, 0.873), [0.024, rise, 0.027], 0x7ae7f9, glow: 0.47)
            }
        }
    }
}

extension OrbitMesh {
    mutating func clockwork(_ frame: IslandSite, radius: Float, time: Float, amount: Float) {
        for i in 0..<4 {
            let s = frame.placing(.tower(i, radius: radius))
            let pivot = s.point(0, 1.378, 0.946)
            let angle = 0.34 * sin(.pi * time + Float(i) * .pi / 2)
            let center = pivot + (s.x * sin(angle) - s.y * cos(angle)) * (0.726 * amount)
            let width = s.x * (0.028 * amount)
            quad(pivot - width, center - width, center + width, pivot + width, tint(0xffb950), glow: 0.52)
            var a = center + s.x * (0.177 * amount)
            for j in 1...8 {
                let theta = Float(j) * .pi / 4
                let b = center + (s.x * cos(theta) + s.y * sin(theta)) * (0.177 * amount)
                tri(a, b, center + s.z * 0.064, tint(j <= 4 ? 0xffe885 : 0xe68424), glow: 0.51)
                a = b
            }
        }
        // The cuckoo traces a small circle above the hour marks. It stays
        // well outside the beacon and the winding key turns once per lap.
        let orbit = 4.015 - time * 0.53
        let axis = frame.radial(orbit)
        let up = frame.y * cos(0.62) + axis * sin(0.62)
        let height = 2.16 + 0.26 * sin(4.12 * time)
        let bird = IslandSite(frame.origin + up * (radius + height), up: up, front: cross(frame.y, axis))
        cuckoo(bird, time: time, size: amount * 1.24, key: orbit)
    }

    private mutating func cuckoo(_ s: IslandSite, time: Float, size: Float, key: Float) {
        func p(_ x: Float, _ y: Float, _ z: Float) -> Vector3 { s.point(x * size, y * size, z * size) }
        let gold = tint(0xffb739), sun = tint(0xffe583), teal = tint(0x155579)
        let head = p(0, 0.204, 0.245)
        sphere(head, .init(repeating: 0.211 * size), gold, sides: 8, rings: 4, glow: 0.43)
        let bow = p(0, 0.091, 0.377)
        let tail = p(0, -0.034, -0.41)
        var a = p(0.21, 0, 0)
        for i in 1...8 {
            let t = Float(i) * .pi / 4
            let b = p(0.21 * cos(t), 0.196 * sin(t), 0)
            tri(a, b, bow, i <= 4 ? gold : sun, glow: 0.37)
            tri(b, a, tail, i <= 4 ? teal : gold, glow: 0.34)
            a = b
        }
        let lift = sin(7.18 * time)
        let tip = p(0, 0.169, 0.637)
        let spindle = p(0, 0.357, -0.083)
        let lever = (s.x * cos(key) + s.z * sin(key)) * size
        let root = p(0, 0.129, -0.083)
        let half = lever * 0.024
        quad(root - half, root + half, spindle + half, spindle - half, gold, glow: 0.47)
        for sign: Float in [-1, 1] {
            let cheek = p(0.178 * sign, 0.232, 0.336)
            let u = s.z * (0.057 * size), v = s.y * (0.054 * size)
            quad(cheek - u, cheek + v, cheek + u, cheek - v, tint(0x191c40))
            let beak = p(0.102 * sign, 0.172, 0.405)
            tri(beak, tip, p(0, 0.236, 0.424), tint(0xff6429), glow: 0.62)
            tri(beak, p(0, 0.126, 0.402), tip, tint(0xc03e2f), glow: 0.41)
            let shoulder = p(sign * 0.14, 0.067, 0.146)
            let elbow = p(sign * 0.512, 0.183 + 0.183 * lift, 0.085)
            let end = p(sign * 0.81, 0.123 + 0.407 * lift, -0.246)
            let fold = p(sign * 0.387, 0.069 + 0.166 * lift, -0.25)
            quad(shoulder, elbow, fold, tail, gold, glow: 0.53)
            tri(elbow, end, fold, sun, glow: 0.61)
            tri(fold, end, p(sign * 0.592, 0.087 + 0.358 * lift, -0.409), teal, glow: 0.43)
            let plume = p(0.154 * sign, 0.032, -0.714)
            tri(p(0, 0, -0.24), plume, p(0.022 * sign, 0.01, -0.685), teal)
            let handle = spindle + lever * (0.194 * sign)
            let middle = (spindle + handle) * 0.5
            for edge: Float in [-1, 1] {
                let y = s.y * (size * edge)
                quad(middle + y * 0.099, handle, middle + y * 0.044, spindle, sun, glow: 0.67)
            }
            let joint = p(sign * 0.219, 0.012, 0)
            var previous = joint + s.z * (0.107 * size)
            for j in 1...6 {
                let a = Float(j) * .pi / 3
                let next = joint + (s.z * cos(a) + s.y * sin(a)) * (0.107 * size)
                tri(previous, next, joint + s.x * (sign * 0.041 * size), teal, glow: 0.46)
                previous = next
            }
        }
    }
}
