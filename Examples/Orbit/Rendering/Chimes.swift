import Foundation
import ShakerGeometry

extension OrbitMesh {
    mutating func halo(at center: Vector3, x: Vector3, y: Vector3, width: Float, color: Vector3,
                       start: Float = 0, arc: Float = 6.283185, steps: Int = 48, emission: Float = 1) {
        var last = x * cos(start) + y * sin(start)
        for i in 1...steps {
            let a = start + arc * Float(i) / Float(steps)
            let next = x * cos(a) + y * sin(a)
            quad(center + last, center + (1-width)*last, center + (1-width)*next, center + next,
                 color, glow: emission)
            last = next
        }
    }

    mutating func markers(_ flight: Flight, time: Float, intro: Float, frustum: OrbitFrustum? = nil) {
        let gold = tint(0xffdd80)
        for body in flight.planets where body.id != .eclipse {
            let lit = flight.lit.contains(body.id)
            let next = body.id == flight.goal
            let color = lit ? tint(0x83ffeb) : gold
            let foot = body.beacon
            let center = foot + Vector3(0, -0.04, 0)
            // Spend the dynamic mesh budget on the bell in front of us.
            // Distant pads need far fewer facets for a smooth silhouette.
            let distance = (flight.position - foot).length
            // The base sphere also encloses the unit rings 0.102 m above it.
            // The bell and guidance above the pad can enter the shot alone.
            let base: Float = 1.04
            if frustum?.intersects(center, radius: base) ?? true {
                let farPad = distance > 17
                let steps = farPad ? 24 : 48
                tube(center, center + [0,0.095,0], base, 1.0, tint(0x254556), sides: farPad ? 16 : 32)
                halo(at: foot + [0,0.062,0], x: [1,0,0], y: [0,0,1], width: 0.06, color: color, steps: steps)
                halo(at: foot + [0,0.062,0], x: [0.74,0,0], y: [0,0,0.74], width: 0.02, color: color, steps: steps)
            }
            guard intro < 0.7 else { continue }
            if lit {
                if body.id != .meadow && body.id == flight.checkpoint && flight.revealTime > 0 &&
                    flight.countermelody == nil && flight.canLaunch {
                    beaconBell(flight, on: body, time: time, approach: 1, release: 2 - flight.revealTime)
                }
                continue
            }
            // Ember's ceiling bell comes first. Its summit only becomes
            // a destination after the pilot has walked the glowing arch.
            let near = next && flight.countermelody == nil ? Flight.smooth((15 - distance) / 4) : 0
            if near > 0 && (body.id != .ember || flight.emberBell) {
                beaconBell(flight, on: body, time: time, approach: near)
            }
            let far = 1 - near
            guard far > 0.01 else { continue }
            let pivot = foot + Vector3(0, 1.6 + 0.18 * sin(time * 1.8) + 2.7 * near, 0)
            let radial = Vector3(cos(time), 0, sin(time))
            let vertical = Vector3(0, 1, 0)
            let radius = 0.78 * far
            halo(at: pivot, x: radial * radius, y: vertical * radius, width: 0.072, color: color, steps: 32)
            tube(pivot, pivot + vertical * (0.6 * far), 0.29 * far, 0, gold, sides: 5, glow: 0.96)
            tube(pivot, pivot - vertical * (0.6 * far), 0.29 * far, 0, tint(0xffb35f), sides: 5, glow: 0.96)
            if next {
                for i in 0..<7 {
                    let t = (Float(i)+time*1.6).truncatingRemainder(dividingBy: 7)
                    let a = pivot + vertical * (0.94 + t * 0.46)
                    tube(a, a + vertical*0.21, 0.045 * far, 0.025 * far, gold, sides: 4, glow: 1)
                }
            }
        }
        for bubble in flight.bubbles where intro < 0.1 && (flight.position - bubble.center).length < 21 {
            let chime = flight.objective == .resonance && bubble == flight.chimeBubble
            let depth = 1 - bubble.rate(at: flight.position)
            for k in 0..<3 {
                let a = Float(k) * 2.094 + time * 0.2
                let x = Vector3(cos(a), 0, sin(a)) * bubble.radius
                let y = Vector3(0,bubble.radius,0)
                halo(at: bubble.center, x: x, y: y, width: chime ? 0.014 : 0.007 + depth * 0.012, color: tint(0x9af5ff),
                     start: time*0.66+Float(k), arc: 4.1, steps: 30)
                // One winding dial in the first field. Its ticks move with
                // local time and come to life as the pilot crosses the rim.
                if k == 0 && flight.firstTransfer && bubble != flight.chimeBubble {
                    for i in 0..<9 {
                        let angle = time * 0.66 + Float(i) * 0.5
                        let spoke = x * cos(angle) + y * sin(angle)
                        let across = y * cos(angle) - x * sin(angle)
                        let start = bubble.center + spoke
                        let width = across * (0.009 + depth * 0.012)
                        let length: Float = i.isMultiple(of: 4) ? 0.065 : 0.034
                        tri(start - width, start + width, start - spoke * (length + depth * 0.05),
                            i == 0 ? gold : tint(0x91fcff), glow: 1)
                    }
                }
            }
        }
    }
}
