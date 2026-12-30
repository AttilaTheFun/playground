import Foundation
import ShakerGeometry
import ShakerWorld

extension OrbitMesh {
    private static let bellSwing = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 0), Timed(0.46, at: 0.07), Timed(-0.35, at: 0.19),
        Timed(0.19, at: 0.31), Timed(0, at: 0.46)
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    /// A bell descends from the plume as the pilot approaches. The lower
    /// edge stays above the helmet, even when walking through the pad.
    mutating func beaconBell(_ flight: Flight, on body: FlightPlanet, time: Float,
                             approach: Float, release: Float = 0) {
        let up = Vector3(0, 1, 0)
        let distance = (flight.position - body.beacon).length
        let high = Flight.smooth((distance - 1.4) / 4.6)
        let rise = 2.25 + 2.05 * high + 0.042 * sin(time * 2.1)
        let face = abs(flight.forward.y) > 0.99 ? cross(flight.right, up) : -flight.forward
        let frame = IslandSite(body.beacon + up * rise, up: up, front: face)
        let decay = 1 - Flight.smooth((release - 0.12) / 0.43)
        if release > 0 {
            songbird(frame, from: body.id, pilot: flight.position, age: release)
            if decay < 0.01 { return }
        }
        let lift = (0.92 + 0.33 * high) * approach * decay
        let ready = body.id == .chime && flight.chimeReady && !flight.actionLock
        let pull: Float = body.id == .tide ? flight.pearlCharge : 0
        let power = ready ? 1 : pull
        let yellow = tint(0xffdc73), mint = tint(0x82ffea)
        let angle = (0.10 + 0.17 * power) * sin(time * 3) + (Self.bellSwing?.value(at: release) ?? 0)
        bell(frame, id: body.id, size: lift, angle: angle, power: power)

        // A luminous trail ends at the actual contact point. Keep the sky
        // free of guides above the bell so its loop reads against the stars.
        for i in 0..<6 {
            let s = (Float(i) + time * 1.6).truncatingRemainder(dividingBy: 6) / 6
            let p = body.beacon + up * (0.21 + s * (rise - 1.06))
            let w = 0.052 * sin(.pi * s) * lift
            if w < 0.004 { continue }
            quad(p + frame.x * w, p + up * (2 * w), p - frame.x * w, p - up * (2 * w), yellow, glow: 1)
        }
        if release > 0 { return }
        if pull > 0 {
            halo(at: frame.origin, x: frame.x * 0.68, y: up * 0.68, width: 0.073, color: mint,
                 start: .pi / 2, arc: -pull * 2 * .pi, steps: 32)
        }
        if ready {
            for sign: Float in [-1, 1] {
                for i in 0...1 {
                    let r = 0.72 + 0.16 * Float(i) + 0.05 * sin(time * 8)
                    halo(at: frame.origin, x: frame.x * (sign * r), y: up * r,
                         width: 0.071, color: mint, start: -0.61, arc: 1.22, steps: 9)
                }
            }
        }
    }

    /// A recovered voice takes the shape of one member of the final flock.
    /// Follow the turn toward the next world, then fly over the horizon.
    private mutating func songbird(_ frame: IslandSite, from id: PlanetID, pilot: Vector3, age: Float) {
        let dye = id.voiceColor
        let ring = Flight.smooth(age / 0.72)
        if ring < 0.97 {
            let r = 0.59 + 0.94 * ring
            halo(at: frame.origin, x: frame.x * r, y: frame.y * r,
                 width: 0.083 * (1 - ring), color: dye, steps: 32)
        }
        let t = (age - 0.12) / 1.48
        guard t > 0 && t < 1 else { return }
        func path(_ s: Float) -> Vector3 {
            let turn = Flight.smooth(s * 2.4)
            let side = 1.57 * sin(5 * s - 0.32)
            let crest = 2.20 + 0.19 * sin(6.28 * s) + 0.76 * s * s
            let end = pilot + frame.x * side + frame.y * crest - frame.z * (0.86 + 9 * s * s)
            return frame.origin + (end - frame.origin) * turn
        }
        let p = path(t)
        let forward = (path(t + 0.02) - p).normalized(or: -frame.z)
        let side = cross(forward, frame.y).normalized(or: frame.x)
        let size = Flight.smooth(t * 4) * Flight.smooth((1 - t) * 3)
        guard size > 0.015 else { return }
        paperBird(at: p, forward: forward, right: side, up: cross(side, forward),
                  flap: 0.19 + 0.79 * sin(21 * t), size: 1.22 * size, wing: dye)
        for i in 1...6 {
            let u = Float(i) / 7
            let q = path(max(0, t - 0.17 * u))
            let r = size * (1 - u) * 0.098
            let x = frame.x * r, y = frame.y * (r * 1.43)
            quad(q + x, q + y, q - x, q - y, i % 2 == 0 ? dye : tint(0xffda71), glow: 1)
        }
    }

    /// Flared brass skirt, enamel waist, crown and swinging clapper. Both
    /// the overhead bell in Ember and the floating chimes use this profile.
    mutating func bell(_ frame: IslandSite, id: PlanetID, size: Float, angle: Float, power: Float) {
        guard size > 0.01 else { return }
        let gold = tint(0xffc343), light = tint(0xffed98), amber = tint(0xe86d21)
        let enamel: Vector3
        switch id {
        case .frost: enamel = tint(0x3d8bdd)
        case .tide: enamel = tint(0x0eadae)
        case .ember: enamel = tint(0xe03d45)
        default: enamel = tint(0x824ac8)
        }
        let bright = tint(0x86ffeb)
        let glaze = enamel + (bright - enamel) * power
        let up = frame.y * cos(angle) + frame.x * sin(angle)
        let bell = IslandSite(frame.origin + (frame.y - up) * (0.36 * size), up: up, front: frame.z)
        let band: [(Float, Float, Vector3)] = [
            (-0.23, 0, amber), (-0.36, 0.47, tint(0x883139)), (-0.30, 0.48, gold),
            (-0.245, 0.44, light), (-0.14, 0.35, amber), (0.09, 0.296, glaze),
            (0.14, 0.294, light), (0.28, 0.249, gold), (0.354, 0.157, gold), (0.38, 0, light)
        ]
        func point(_ row: Int, _ radial: Vector3) -> Vector3 {
            bell.origin + (bell.y * band[row].0 + radial * band[row].1) * size
        }
        var edge = bell.x
        for i in 1...12 {
            let next = i == 12 ? bell.x : bell.radial(Float(i) * .pi / 6)
            for j in 1..<band.count {
                let a = point(j - 1, edge), b = point(j, edge)
                let c = point(j, next), d = point(j - 1, next)
                let glow: Float = j == 5 ? 0.39 + power * 0.51 : 0.32
                if j < band.count - 1 { tri(a, b, c, band[j].2, glow: glow) }
                if j > 1 { tri(a, c, d, band[j].2, glow: glow) }
            }
            edge = next
        }
        halo(at: bell.origin + bell.y * (0.45 * size), x: bell.x * (0.13 * size),
             y: bell.y * (0.15 * size), width: 0.36, color: light, steps: 14)
        let jewel = bell.point(0, -0.02 * size, 0.344 * size)
        let wide = bell.x * (0.094 * size), high = bell.y * (0.13 * size)
        quad(jewel - wide, jewel + high, jewel + wide, jewel - high, light, glow: 1)
        let pivot = bell.origin - up * (0.19 * size)
        let pearl = pivot - (up + bell.x * (0.91 * angle)) * (0.31 * size)
        tube(pivot, pearl, 0.033 * size, 0.03 * size, amber, sides: 5)
        sphere(pearl, .init(repeating: 0.107 * size), bright, sides: 7, rings: 4, glow: 0.84)
    }
}
