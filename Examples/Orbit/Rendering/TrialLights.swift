import Foundation
import ShakerGeometry

extension OrbitMesh {
    /// The lit edge is the exact crossing plane used by the simulation.
    /// Three fins show its orientation when the ring is nearly edge-on.
    mutating func trials(_ flight: Flight, time: Float) {
        guard let test = flight.trialPresentation else { return }
        let bright = tint(0x94ffeb)
        for gate in test.rings {
            let n = gate.normal.normalized(or: flight.up)
            let side = abs(n.y) < 0.9 ? Vector3(0,1,0) : Vector3(1,0,0)
            let x = cross(n, side).normalized()
            let y = cross(n, x)
            let r = gate.radius
            let point = gate.center
            let active = gate.active && !gate.complete
            let color = gate.complete ? tint(0x55b8aa)
                : active ? (test.ready ? bright : tint(0xffcc54)) : tint(0xb0a4de)
            halo(at: point, x: x*r, y: y*r, width: active ? 0.065 : 0.032,
                 color: color, steps: 32, emission: active ? 1.0 : 0.38)
            if !active { continue }
            let pulse = 0.5 + 0.5 * sin(time * 5)
            let outer = r + 0.09 + 0.055 * pulse
            for j in 0..<3 {
                let phase = Float(j) * 2.094395 + time * 0.85
                halo(at: point + n * 0.015, x: x*outer, y: y*outer,
                     width: 0.04, color: bright, start: phase + 0.15, arc: 1.4, steps: 9)
                let radial = x * cos(phase) + y * sin(phase)
                let foot = point + radial * outer
                let tip = foot - radial * 0.10 + n * (0.14 + 0.09 * pulse)
                tube(foot, tip, 0.088, 0.015, color, sides: 4, glow: 0.97)
            }
        }
        guard let echo = flight.trialEcho else { return }
        let ice = tint(0x7bf8ff)
        let p = echo.position, s = echo.right, up = echo.up, ahead = echo.forward
        halo(at: p, x: s * 0.30, y: up * 0.30, width: 0.068, color: bright, steps: 23)
        tube(p - up * 0.10 - ahead * 0.12, p, 0.055, 0.117, ice, sides: 7, glow: 0.95)
        for i in 1..<4 {
            let base = p + s * ((Float(i) - 1.5) * 0.047)
            let length: Float = i == 3 ? 0.085 : 0.11
            tube(base, base + ahead * length - up * 0.045, 0.026, 0.019, ice, sides: 4, glow: 0.94)
        }
        tube(p - ahead * 0.06, p - s * 0.13 + up * 0.024, 0.05, 0.02, bright, sides: 6, glow: 1)
        let index = p - s * 0.07
        let tip = index + ahead * 0.19
        tube(index, tip, 0.03, 0.024, ice, sides: 5, glow: 0.94)
        tube(tip, tip + ahead * 0.06, 0.032, 0, tint(0xfff2ad), sides: 5, glow: 1)
    }
}
