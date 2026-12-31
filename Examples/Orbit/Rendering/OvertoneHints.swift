import Foundation
import ShakerGeometry

extension OrbitMesh {
    /// Small rose sparks climb over the horizon. They share the existing
    /// signal mesh and point along the same local path that guides the ear.
    mutating func overtoneSparks(_ flight: Flight, time: Float) {
        // Meadow's last trail appears only when the player asks to listen.
        guard let id = flight.ground,
              flight.trail?.planet == id || (id != .meadow && flight.clueWorld == id) else { return }
        let body = flight.planet(id)
        let path = OvertoneTrail.path(id)
        guard path.count >= 3 else { return }
        let returning = flight.trail?.returning == true
        let rose = tint(returning ? 0x83ffeb : 0xff78b5)
        let light = tint(returning ? 0xffe997 : 0xffd9ed)
        for i in 1..<(path.count - 1) {
            if let leg = flight.trail, returning ? i > leg.index : i < leg.index { continue }
            let n = body.rotation.rotate(path[i])
            let pos = body.center + n * (body.radius + 0.72)
            guard (pos - flight.position).lengthSquared < 100 else { continue }
            let next = body.rotation.rotate(path[returning ? i - 1 : i + 1])
            let along = (next - n * dot(next, n)).normalized()
            let phase = 3.2 * time + Float(i) * (returning ? 0.9 : -0.9)
            let pulse = 0.5 + 0.5 * sin(phase)
            let point = pos + n * (0.10 * sin(phase)) + along * (0.07 * pulse)
            let r: Float = (flight.trail?.index == i ? 0.14 : 0.10) + 0.025 * pulse
            tube(point, point + n * (1.7 * r), r, 0, light, sides: 4, glow: 0.90)
            tube(point, point - n * (1.7 * r), r, 0, rose, sides: 4, glow: 1)
            let tail = point - along * (0.36 + 0.12 * pulse)
            tube(tail - n * 0.08, point, 0.008, r * 0.5, rose, sides: 4, glow: 0.97)
        }
    }
}
