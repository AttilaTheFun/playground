import Foundation
import ShakerGeometry

extension OrbitMesh {
    private static let fadeDistance: Float = 15

    /// The surface mesh is not a bound for moving details. Use the furthest
    /// excursion of each effect, including its wings, sails or spark tips.
    static func accentRadius(_ body: FlightPlanet, distance: Float) -> Float {
        let r = body.radius
        switch body.id {
        case .meadow where distance < fadeDistance:
            let source = Vector3(0.14, r + 1.78, 0).length
            let drift = Vector3(6.3 + 0.47, 1.8 + 1 + 0.17, 2.3).length
            return source + drift + Vector3(0.088, 0.063 * 2.7, 0).length
        case .meadow:
            return Vector3(0, r + 2.4, 0.92).length + Vector3(0.46, 1.9, 0.055).length
        case .frost:
            let rise = r + 1.52 + 0.24 + 2 * 0.21
            return Vector3(3.64, rise, 0).length + Vector3(0.65, 0.14, 0).length
        case .tide:
            // The tail spray travels further than the waves or fish.
            return Vector3(1.89, r + 4.74 / 4, 0).length + 1.43 * 0.08
        case .ember:
            return Vector3(0.24 + 0.91, r + 2.18 + 2.52, 0).length + 1.43 * 0.087
        case .chime:
            return Vector3(1.04 * 0.12 + 0.02, r + 0.074, 0).length
        case .eclipse: return 0
        }
    }

    /// The supplied pose and playhead determine every vertex. A paused or
    /// rewound frame can be rendered without an animator or a random stream.
    mutating func islandAccents(_ id: Int, radius: Float, center: Vector3, rotation: Quaternion,
                                distance: Float, time: Float) {
        let basis = IslandSite(center, up: rotation.rotate([0, 1, 0]), front: rotation.rotate([0, 0, 1]))
        let amount = min(1, max(0, (Self.fadeDistance - distance) / 6))
        switch id {
        case 0:
            sails(basis.placing(.mill(radius: radius)), time: time, near: amount > 0)
            if amount > 0 { seeds(basis, radius, time, amount) }
        case 1:
            let span = min(1, max(0, (26 - distance) / 5))
            if span > 0 { swallows(basis, radius, time, span) }
        case 2:
            if amount > 0 {
                breakers(basis, radius, time, amount)
                shoals(basis, radius, time, amount)
            }
        case 3:
            if amount > 0 { cinders(basis, radius, time, amount) }
        case 4:
            hand(basis, radius: radius, angle: 1.08 + time * 0.72, tip: 0.7)
            hand(basis, radius: radius, angle: -1.05 + time * 0.06, tip: 0.53)
        default: break
        }
    }

    private mutating func sails(_ s: IslandSite, time: Float, near: Bool) {
        let hub = s.point(0, 2.4, 0.92)
        let a = 0.46 + time * 0.93 + 0.13 * sin(time * 0.83)
        var axis = cos(a) * s.x + sin(a) * s.y
        for _ in 0..<4 {
            let b = IslandSite(hub, up: axis, front: s.z)
            quad(b.point(0, 0.48, 0), b.point(0.31, 0.66, -0.03),
                 b.point(0.46, 1.82, 0.04), b.point(0, 1.82, 0), tint(0xfff3cc), glow: 0.12)
            quad(b.point(-0.06, 0, 0), b.point(0.06, 0, 0), b.point(0.04, 1.9, 0.055),
                 b.point(-0.04, 1.9, 0.055), tint(0x7a4c42))
            quad(b.point(0, 1.51, 0.021), b.point(0.41, 1.51, 0.046),
                 b.point(0.44, 1.68, 0.05), b.point(0, 1.68, 0.018), tint(0xff6838))
            if near {
                for j in 1...3 {
                    let y = 0.57 + Float(j) * 0.26
                    quad(b.point(0, y, 0.019), b.point(0.35, y, 0.022),
                         b.point(0.35, y + 0.029, 0.022), b.point(0, y + 0.029, 0.019), tint(0xb46a40))
                }
            }
            axis = cross(s.z, axis)
        }
    }

    private mutating func seeds(_ frame: IslandSite, _ r: Float, _ time: Float, _ amount: Float) {
        let source = frame.placing(IslandSite(-2.65, -5.67, radius: r)).point(0.14, 1.78, 0)
        for i in 0..<11 {
            let n = Float(i)
            let t = time * 0.129 + n * 0.618
            let age = t - floor(t)
            let scale = amount * sin(.pi * age)
            if scale < 0.035 { continue }
            let x = 6.3 * age + sin(n * 3.42 + time * 1.76) * age * 0.47
            let y = age * (1.8 + cos(4.71 * n)) + sin(time * 1.7 + n) * 0.17
            let tip = source + frame.x * x + frame.y * y + frame.z * (age * sin(n) * 2.3)
            let right = frame.x * (0.088 * scale), up = frame.y * (0.063 * scale)
            let tail = tip - up * 2.7 - right * 0.68
            tri(tip - right, tip, tip - right * 0.53 + up, tint(0xfff3b3), glow: 0.72)
            tri(tip, tip + right, tip + right * 0.33 + up, tint(0xfffeed), glow: 0.74)
            tri(tail, tip + right * 0.13, tip - right * 0.13, tint(0xffcf75), glow: 0.64)
        }
    }

    private mutating func swallows(_ s: IslandSite, _ r: Float, _ time: Float, _ span: Float) {
        for j in 0..<3 {
            let k = Float(j)
            let phase = 0.52 * time - 0.36 * k
            let right = s.radial(phase)
            let forward = cross(right, s.y)
            let up = s.y
            let rise = r + 1.52 + 0.24 * sin(phase * 3 + k) + 0.21 * k
            let center = s.origin + rise * up + right * (3.64 - k * 0.49)
            let size = span * (1 - 0.12 * k)
            let flap = 0.22 + 0.77 * sin(6.5 * time - k * 1.34)
            paperBird(at: center, forward: forward, right: right, up: up, flap: flap, size: size)
        }
    }

    mutating func paperBird(at center: Vector3, forward: Vector3, right: Vector3, up: Vector3,
                            flap: Float, size: Float, wing: Vector3 = tint(0xfff5d0)) {
        let lift = up * sin(flap), reach = right * cos(flap)
        let head = center + forward * (0.37 * size)
        let tail = center - forward * (0.47 * size)
        let keel = center - up * (0.102 * size)
        for sign: Float in [-1, 1] {
            let shoulder = center + right * (sign * 0.075 * size)
            let elbow = center + (lift + sign * reach) * (0.35 * size)
            let tip = center + (lift + sign * reach) * (0.65 * size) - forward * (0.14 * size)
            let rear = elbow - forward * (0.23 * size)
            tri(keel, shoulder, head, tint(0xffc24a), glow: 0.33)
            tri(shoulder, keel, tail + sign * right * (0.11 * size), tint(0xfe6846), glow: 0.28)
            tri(shoulder, elbow, rear, wing, glow: 0.43)
            tri(shoulder, rear, tail, tint(0xffaf4e), glow: 0.29)
            tri(rear, elbow, tip, tint(0xfffbeb), glow: 0.59)
        }
    }

    private mutating func breakers(_ s: IslandSite, _ r: Float, _ time: Float, _ amount: Float) {
        for i in 0..<12 {
            let n = Float(i)
            let t = 0.28 * time + 0.618 * n
            let age = t - floor(t)
            let size = sin(.pi * age) * amount
            if size < 0.03 { continue }
            let z = (n - 5) * 0.98 + age * 1.68 - 0.84
            let x = 4.28 * sin(n * 1.77 + 0.3 * age)
            let wave = s.placing(IslandSite(x, z, radius: r))
            let half = 0.71 * size
            let crest = 0.109 * size
            var p = wave.point(-half, 0.023, 0.1)
            for j in 1...6 {
                let a = Float(j) / 3 - 1
                let b = wave.point(half * a, 0.023 + crest * (1 - a * a), 0.1 * a * a)
                let lower = wave.z * (size * 0.106) - wave.y * crest
                quad(p, p + lower, b + lower, b, tint(0xc2fff9), glow: 0.38)
                p = b
            }
        }
        let tail = s.placing(IslandSite(0, 10.38, radius: r))
        for i in 0..<8 {
            let t = time * 0.68 + Float(i) * 0.618
            let age = t - floor(t)
            let tip = tail.origin + tail.radial(Float(i) * 2.4) * (age * 1.89)
            let p = tip + tail.y * (age * (1 - age) * 4.74)
            let w = 0.08 * sin(.pi * age) * amount
            if w > 0.003 { spark(p, tail.x * w, tail.y * w, 0xe3ffff) }
        }
    }

    private mutating func cinders(_ s: IslandSite, _ r: Float, _ time: Float, _ amount: Float) {
        for sign: Float in [-1, 1] {
            let vent = s.placing(IslandSite(sign < 0 ? -6.8 : 6.54, sign < 0 ? 1.1 : -2, radius: r))
            for i in 0..<16 {
                let n = Float(i)
                let t = time * (0.35 + 0.012 * n) + n * 0.618 + sign
                let age = t - floor(t)
                let center = vent.origin + vent.y * (2.18 + age * 2.52)
                let p = center + vent.radial(age * 2.6 + n * 3.7) * (0.24 + age * 0.91)
                let w = 0.087 * sin(.pi * age) * amount
                if w > 0.003 { spark(p, vent.z * w, vent.y * w, i % 3 == 0 ? 0xff7b35 : 0xffcf56) }
            }
        }
    }

    private mutating func shoals(_ s: IslandSite, _ r: Float, _ time: Float, _ amount: Float) {
        for j in 0..<6 {
            let i = Float(j % 3)
            let group: Float = j < 3 ? 1 : -1
            let angle = group * (time * 0.34 - 0.168 * i) + (j < 3 ? 0 : 2.8)
            let axis = s.radial(angle)
            let t = 0.58 + 0.12 * group + 0.091 * sin(2.1 * angle + 1.7 * i)
            let up = axis * sin(t) + s.y * cos(t)
            let forward = cross(axis, s.y) * group
            let right = cross(up, forward)
            let center = s.origin + up * (r + 0.034)
            let size = (0.284 - 0.031 * i) * amount
            let side = right * (0.37 * size)
            let nose = center + forward * size
            let tail = center - forward * (0.8 * size)
            let hinge = tail - forward * (0.51 * size) + side * (0.81 * sin(time * 7 + i))
            let color = tint(j < 3 ? 0xfc8848 : 0x1f5892)
            let rightFin = center + side, leftFin = center - side
            tri(nose, rightFin, leftFin, color, glow: 0.14)
            tri(leftFin, rightFin, tail, color * 0.85)
            let back = hinge - forward * (0.19 * size)
            quad(tail, back + side, hinge, back - side, color)
            tri(rightFin, tail + 1.42 * side, tail, color * 0.81)
            tri(leftFin, tail, tail - 1.42 * side, color * 0.81)
            let band = center + forward * (size * 0.37) + up * 0.003
            let w = 0.66 * side, step = forward * (size * 0.14)
            quad(band - w, band - w + step, band + w + step, band + w, tint(0xf9fcd1), glow: 0.41)
        }
    }

    private mutating func spark(_ p: Vector3, _ x: Vector3, _ y: Vector3, _ rgb: Int) {
        quad(p - x, p - 1.43 * y, p + x, p + 1.43 * y, tint(rgb), glow: 0.91)
    }

    private mutating func hand(_ s: IslandSite, radius: Float, angle: Float, tip: Float) {
        let direction = s.radial(angle - .pi / 2)
        let across = cross(s.y, direction)
        var previous = s.y * cos(0.19) + direction * sin(0.19)
        for i in 1...6 {
            let t = Float(i) / 6
            let a = 0.19 + t * (tip - 0.19)
            let next = s.y * cos(a) + direction * sin(a)
            let width = (1.04 - t) * 0.12
            let start = s.origin + previous * (radius + 0.074)
            let end = s.origin + next * (radius + 0.074)
            quad(start - across * (width + 0.02), end - across * width,
                 end + across * width, start + across * (width + 0.02), tint(0xffc65d), glow: 0.41)
            previous = next
        }
    }
}

extension IslandSite {
    func placing(_ s: Self) -> Self {
        func world(_ v: Vector3) -> Vector3 { x * v.x + y * v.y + z * v.z }
        return Self(origin + world(s.origin), up: world(s.y), front: world(s.z))
    }
}
