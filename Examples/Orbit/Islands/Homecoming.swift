import Foundation
import ShakerGeometry

extension PlanetID {
    /// Each bird keeps its color from the first encounter to dawn.
    var voiceColor: Vector3 {
        switch self {
        case .meadow: tint(0x52efaa)
        case .frost: tint(0x91edff)
        case .tide: tint(0x20cdec)
        case .ember: tint(0xff5152)
        case .chime: tint(0xc99bff)
        case .eclipse: tint(0xffd34f)
        }
    }
}

extension OrbitMesh {
    /// Six voices leave the telescope one by one. The flock from Frost
    /// gathers around a sunflower with the same tilted orbit as the title.
    mutating func homecoming(_ flight: Flight, time: Float) {
        guard flight.won && flight.dawn > 0.2 else { return }
        let meadow = flight.planet(.meadow)
        let scope = IslandSite.observatory(radius: meadow.radius).telescope
        let mouth = meadow.center + meadow.rotation.rotate(scope.point(0, 1.57, 0))
        let beam = meadow.rotation.rotate(scope.y)
        let up = Vector3(0, 1, 0)
        let face = meadow.rotation.rotate(Vector3(0.41, 0, 0.91).normalized())
        let sky = IslandSite(mouth + up * 2.74, up: up, front: face)
        for (i, world) in PlanetID.allCases.enumerated() {
            let n = Float(i)
            let age = (flight.dawn - 0.2 - n * 0.047) / 0.34
            guard age > 0.01 else { continue }
            let spread = Flight.smooth(age)
            let angle = n * (.pi / 3) + 4.35 * flight.dawn
            let outward = sky.x * cos(angle) + up * sin(angle)
            let tangent = cross(face, outward)
            let wing = world.voiceColor
            let crest = sky.origin + outward * 1.83 + face * (0.33 * sin(2 * angle))
            let p = mouth * (1 - spread) + crest * spread
            let bird = p + (beam * 1.16 - tangent * 0.68) * sin(.pi * spread)
            let heading = (beam * (1 - spread) + tangent * spread).normalized(or: up)
            let bank = cross(heading, face).normalized(or: sky.x)
            let flap = 0.31 + sin(time * 7.4 - n * 1.85) * 0.63
            let size = (0.65 + spread * 0.38) * Flight.smooth(age * 4)
            paperBird(at: bird, forward: heading, right: bank, up: cross(bank, heading),
                      flap: flap, size: size, wing: wing)
            // Echo the two tones of the trail sparks just beyond the folded
            // tail. The fifth note also lights the gold bird from Eclipse.
            let overtone = world == .eclipse ? flight.allSecrets : flight.secrets.contains(world)
            for j in 1...5 {
                let tail = Float(j) * 0.20
                let trail = bird - heading * (tail * 1.34) - bank * (tail * tail * 0.37)
                let width = size * (1.14 - tail) * 0.061
                var color = wing
                if overtone && j == 2 { color = tint(0xff78b5) }
                if overtone && j == 3 { color = tint(0xffd9ed) }
                quad(trail + sky.x * width, trail + up * width * 1.8,
                     trail - sky.x * width, trail - up * width * 1.8, color, glow: 0.93)
            }
        }
        let bloom = Flight.smooth((flight.dawn - 0.55) / 0.15)
        if bloom > 0.01 { sunflower(sky, scale: bloom, phase: flight.dawn) }
    }

    private mutating func sunflower(_ s: IslandSite, scale: Float, phase: Float) {
        let gold = tint(0xffc23d), lemon = tint(0xfff193)
        let core = s.origin + s.z * 0.05
        for i in 0..<16 {
            let angle = Float(i) * (.pi / 8) + phase
            let ray = s.x * cos(angle) + s.y * sin(angle)
            let side = cross(s.z, ray) * (0.131 * scale)
            let tip = s.origin + ray * ((i.isMultiple(of: 2) ? 1.14 : 0.90) * scale)
            let ridge = s.origin + (ray * 0.66 + s.z * 0.13) * scale
            let edge = s.origin + ray * (0.58 * scale)
            quad(s.origin, edge - side, tip, ridge, gold, glow: 0.88)
            quad(s.origin, ridge, tip, edge + side, lemon, glow: 0.97)
            let a = Float(i) * (.pi / 8), b = a + .pi / 8
            let radius = scale * 0.47
            tri(core + s.z * 0.31 * scale, core + (s.x * cos(a) + s.y * sin(a)) * radius,
                core + (s.x * cos(b) + s.y * sin(b)) * radius, tint(0xfffaf0), glow: 1)
        }
        let axis = s.x * 0.86 + s.y * 0.51
        let tilt = cross(s.z, axis) * 0.32 + s.z * 0.72
        var last = axis * (1.34 * scale)
        for i in 1...36 {
            let a = Float(i) * (.pi / 18)
            let next = (axis * (1.34 * cos(a)) + tilt * sin(a)) * scale
            quad(core + last, core + last * 0.95, core + next * 0.95, core + next,
                 tint(0xff933a), glow: 0.93)
            last = next
        }
        // Scattered amber petals drift back down to the hill after the burst.
        for i in 0..<42 {
            let n = Float(i), angle = n * 2.4
            let t = Flight.smooth((phase - 0.58 - 0.06 * cos(n)) / 0.32)
            let d = t * (2.48 + 0.85 * sin(n * 1.62))
            let center = s.point(d * cos(angle), d * sin(angle) - 1.91 * t * t, sin(n * 4.7))
            let size = 0.078 * sin(.pi * t)
            if size < 0.004 { continue }
            let long = (s.x * cos(8 * t + n) + s.y * sin(8 * t + n)) * (size * 1.68)
            let width = cross(long, s.z) * 0.34
            tri(center - width, center - long, center + long, gold, glow: 0.8)
            tri(center + long, center - long, center + width, lemon, glow: 0.9)
        }
    }
}
