import Foundation
import ShakerGeometry

struct RepelTrial: Codable, Equatable, Sendable {
    var chargeTime: Float = 0
    var firingTicks = 0
    var fired = false
    var passed = false
    var missed = false

    var charge: Float {
        let beat = (chargeTime / 1.1).truncatingRemainder(dividingBy: 2)
        return 1 - abs(beat - 1)
    }
    var ready: Bool { charge >= 0.58 }
    var progress: Float { fired ? (passed ? 0.5 : 0.25) : charge }

    func rings(in flight: Flight) -> [TrialRing] {
        let world = flight.planet(.meadow)
        let t = flight.countermelody?.elapsed ?? 0
        let upper = Vector3(0.2 * sin(t * 1.8), world.radius + 1.93, -0.75)
        let foot = Vector3(0.86 * sin(t * 1.35), world.radius, -3.5).normalized()
        let landing = world.rotation.rotate(foot)
        return [
            TrialRing(center: world.center + world.rotation.rotate(upper), normal: [0, 1, 0],
                      radius: 1.24, active: !passed, complete: passed, tool: .repel),
            TrialRing(center: world.center + landing * (world.radius + 0.08), normal: landing,
                      radius: 1.46, active: passed, complete: false, tool: .repel),
        ]
    }

    func hint(in flight: Flight) -> String {
        if fired { return passed ? "Steer into the landing ring" : "Steer through the hoop" }
        if !flight.atSpring { return "Return to the beacon to charge" }
        if missed { return "Hold Repel and release on the pulse" }
        if chargeTime == 0 { return "Hold Repel to charge the spring" }
        return ready ? "Release Repel now" : "Hold for the pulse"
    }
}

extension Flight {
    var atSpring: Bool { ground == .meadow && (position - planet(.meadow).beacon).length < 1.4 }

    /// Aiming at the second ring feathers the field to brake across the
    /// spinning surface. Releasing the stick keeps all accumulated momentum.
    func springSteering(_ control: Vector3) -> Vector3 {
        guard let spring = countermelody?.burst, spring.passed, control.lengthSquared > 0.1 else {
            return control
        }
        let world = planet(.meadow)
        let outward = (position - world.center).normalized()
        func tangent(_ v: Vector3) -> Vector3 { v - outward * dot(v, outward) }
        let ring = spring.rings(in: self)[1]
        let offset = tangent(ring.center - position)
        let wish = tangent(control).normalized()
        let target = offset.normalized()
        guard dot(wish, target) > 0.45 else { return control }
        let speed = min(4.7, offset.length * 3.8)
        let relative = tangent(velocity - world.surfaceVelocity(at: position))
        let desired = (target * 0.7 + wish * 0.3) * speed
        let force = (desired - relative) * 8 - tangent(gravity(at: position))
        return force.normalized() * min(force.length, 12) * min(1, control.length / 2)
    }

    /// Charge on the ground, then spend that charge as a short burst of
    /// the actual Repel field. A held button alone never launches a jump.
    mutating func playSpring(_ input: FlightInput, dt: Float) -> Bool {
        guard var spring = countermelody?.burst else { return false }
        tool = .repel
        if !spring.fired {
            guard atSpring else { return false }
            if input.action {
                spring.missed = false
                spring.chargeTime += dt
                energy = min(1, energy + dt)
                toolTarget = position - up * 1.9 - forward * 0.45
                toolAcceleration = .zero
                countermelody?.burst = spring
                return true
            }
            guard spring.chargeTime > 0 else { return false }
            spring.fired = true
            spring.firingTicks = Int((11 + spring.charge * 15).rounded())
            spring.chargeTime = 0
            release()
        }
        if spring.firingTicks > 0 {
            operate(FlightInput(action: true, tool: .repel), dt: dt)
            spring.firingTicks -= 1
        } else {
            release()
        }
        countermelody?.burst = spring
        return true
    }

    mutating func checkSpring(from previous: Vector3) {
        guard var spring = countermelody?.burst, spring.fired else { return }
        let rings = spring.rings(in: self)
        if !spring.passed && rings[0].crossed(from: previous, to: position + up * 0.72) {
            spring.passed = true
        }
        if ground != nil {
            let landed = ground == .meadow && (position - rings[1].center).length <= rings[1].radius
            if spring.passed && landed {
                finishTrial(.meadow)
            } else {
                countermelody?.retries += 1
                spring = RepelTrial()
                spring.missed = true
            }
        }
        countermelody?.burst = spring
    }
}
