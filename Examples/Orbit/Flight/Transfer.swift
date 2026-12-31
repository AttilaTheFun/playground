import Foundation
import ShakerGeometry

struct FlightBubble: Codable, Equatable, Sendable {
    var center: Vector3
    var radius: Float
    var scale: Float

    func rate(at point: Vector3) -> Float {
        let depth = (radius - (point - center).length) / (radius * 0.32)
        return 1 - (1 - scale) * Flight.smooth(depth)
    }
}

extension Flight {
    static func smooth(_ amount: Float) -> Float {
        let t = min(1, max(0, amount))
        return t * t * (3 - 2 * t)
    }

    var bubbles: [FlightBubble] {
        let first = planet(.meadow).center * 0.56 + planet(.frost).center * 0.44
        var fields = [
            FlightBubble(center: first + [0, 8.35 + 0.45 * sin(time * 0.84), 0], radius: 3.15, scale: 0.56),
            chimeBubble,
        ]
        if countermelody?.swing.swinging == true, let gate = trialRings.last {
            fields.append(FlightBubble(center: gate.center, radius: 3.2, scale: 0.52))
        }
        return fields
    }

    var canLaunch: Bool {
        guard !won && ground == checkpoint && trialWorld == nil && trail == nil else { return false }
        let reach: Float = checkpoint == .meadow ? 5.5 : 3.6
        return (position - planet(checkpoint).beacon).length <= reach
    }

    /// Solve for a single departure impulse using samples of the actual
    /// gravity field. Once airborne the trajectory is freely steerable.
    func departure(inherited: Vector3) -> (velocity: Vector3, duration: Float, normal: Vector3) {
        let target = planet(goal)
        let from = position - target.center
        let horizontal = Vector3(from.x, 0, from.z).normalized(or: -forward)
        // Approach Ember above the upper lip of its rotating basalt arch.
        let outward = goal == .ember ? (horizontal * 0.5 + Vector3(0, 0.87, 0)).normalized()
            : (horizontal * 0.8 + Vector3(0, 0.6, 0)).normalized()
        let distance = (from - outward * target.radius).length
        let nominal = min(2.35, max(1.25, distance / 9.15))
        let delay: Float = checkpoint == .meadow ? 0.44 : 0
        var impulse = Vector3.zero
        var duration = nominal
        // The far side of the launch signal needs a higher arc to clear
        // the surface. Only request extra hang time when the low arc dips.
        for extra: Float in [0, 0.35, 0.7, 1.05, 1.40] {
            duration = nominal + extra
            let aim = target.center + target.velocity * (duration + delay) + outward * (target.radius - 0.1)
            impulse = (aim - position) / duration + Vector3(0, 4, 0)
            let dt = duration / 24
            for _ in 0..<6 {
                var point = position
                var speed = impulse
                for _ in 0..<24 {
                    let a = gravity(at: point)
                    point += speed * dt + a * (0.5 * dt * dt)
                    speed += a * dt
                }
                impulse += (aim - point) * (0.8 / duration)
            }
            if dot(impulse + inherited, normal) > 0.9 { break }
        }
        return (impulse, duration, outward)
    }
}
