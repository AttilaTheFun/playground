import Foundation
import ShakerGeometry

/// The central patch of Ember's strip is dark on the second journey.
/// Crossing it takes a real spring pull and a release above the far lip.
struct TetherTrial: Codable, Equatable, Sendable {
    static let edge: Float = 1.20
    static let catchZone: ClosedRange<Float> = 1.43...1.66
    static let anchor: Float = 1.68
    static let bell: Float = 1.78
    var swinging = false
    var reachedLip = false
    var crossed = false
    var missed = false

    func presentation(in flight: Flight) -> TrialPresentation {
        let body = flight.planet(.ember)
        let ceiling = body.radius + EmberStrip.height
        let angle = flight.strip?.angle ?? 0
        let ready = swinging && Self.catchZone.contains(angle)
        let progress = min(1, max(0, (angle - Self.edge) / (Self.catchZone.upperBound - Self.edge)))
        func radial(_ angle: Float) -> Vector3 { body.rotation.rotate(EmberStrip.outward(angle)) }
        let entrance = TrialRing(center: flight.caveEntrance, normal: radial(EmberStrip.entrance),
                                 radius: 1.08, active: !flight.inverted && !flight.emberBell,
                                 complete: flight.inverted || flight.emberBell, tool: .anchor)
        let lip = TrialRing(center: body.center + radial(Self.edge) * (ceiling - 0.08),
                            normal: -radial(Self.edge), radius: 0.82,
                            active: flight.inverted && !swinging && !crossed, complete: crossed, tool: .tether)
        let gate = TrialRing(center: body.center + radial(1.55) * (ceiling - 1.4),
                             normal: body.rotation.rotate(EmberStrip.along(1.55)),
                             radius: 1.2, active: swinging, complete: crossed, tool: .tether)
        let cue: TrialCue
        if flight.emberBell {
            cue = flight.inverted ? .jump("to drop from the bell") : .guide("Carry the spark to the beacon")
        } else if swinging {
            cue = ready ? .release("now") : .hold("for the far strip")
        } else if flight.onStrip {
            if crossed { cue = .guide("Walk to the hanging bell") }
            else if angle >= Self.edge - 0.03 {
                cue = flight.actionLock ? .release("before the swing") : .hold("to swing across")
            } else { cue = .guide("Walk to the broken strip") }
        } else if flight.inverted { cue = .guide("Ride the rising field") }
        else if flight.latchPoint != nil { cue = .press("to flip") }
        else if missed { cue = .retry }
        else { cue = .guide("Enter the glowing arch") }
        return TrialPresentation(name: "Ember swing", cue: cue,
                                 tool: flight.inverted && !crossed ? .tether : .anchor,
                                 rings: [entrance, lip, gate], progress: crossed ? 1 : progress, ready: ready)
    }
}

extension Flight {
    var emberTarget: Vector3 {
        if emberBell { return planet(.ember).beacon }
        if !inverted { return caveApproach }
        if let ride = strip, ride.angle >= TetherTrial.edge - 0.03, countermelody?.swing.crossed != true {
            return trialRings.last?.center ?? destination
        }
        return trialRings.first(where: \.active)?.center ?? ceilingBell ?? destination
    }

    mutating func resetSwing() {
        guard var trial = countermelody?.swing else { return }
        trial.swinging = false
        trial.missed = false
        countermelody?.swing = trial
        tool = .anchor
        guard trial.reachedLip && !emberBell else { return }
        let body = planet(.ember)
        let angle = trial.crossed ? TetherTrial.catchZone.lowerBound : TetherTrial.edge
        let local = EmberStrip.outward(angle) * (body.radius + EmberStrip.height)
        var ride = EmberStrip(point: local)
        ride.attached = true
        strip = ride
        position = body.center + body.rotation.rotate(local)
        velocity = body.surfaceVelocity(at: position)
        normal = -body.rotation.rotate(EmberStrip.outward(angle))
        up = normal
        forward = body.rotation.rotate(EmberStrip.along(angle))
    }

    /// While in the gap, retain velocity in world space, including the
    /// rotating ceiling's motion. Only tension and gravity bend the arc.
    mutating func swing(_ input: FlightInput, dt: Float) -> Bool {
        guard var trial = countermelody?.swing, !trial.crossed, var ride = strip else { return false }
        let body = planet(.ember)
        let ceiling = body.radius + EmberStrip.height
        let pivot = body.rotation.rotate(EmberStrip.outward(TetherTrial.anchor)) * (ceiling - 0.72) + body.center
        if !trial.swinging {
            guard ride.attached && ride.angle >= TetherTrial.edge - 0.03 else { return false }
            trial.reachedLip = true
            countermelody?.swing = trial
            guard input.action && !actionLock else { return false }
            trial.swinging = true
            trial.missed = false
            ride.attached = false
            ground = nil
            airTime = 0
            tool = .tether
            tetherLength = 1.1
        }
        let ready = TetherTrial.catchZone.contains(ride.angle)
        if !input.action || ride.angle > TetherTrial.catchZone.upperBound || airTime > 1.45 ||
            ride.radius < body.radius + 1.68 || energy <= 0 {
            trial.swinging = false
            trial.crossed = ready && !input.action
            trial.missed = !trial.crossed
            release()
            if trial.crossed {
                ride.lift = max(0, ride.lift)
                ride.motion.y = min(4.6, max(0, ride.motion.y))
                strip = ride
                energy = 1
            } else {
                rideStrip(.zero, dt: dt, drop: true, assist: false)
                countermelody?.retries += 1
                energy = 1
            }
            countermelody?.swing = trial
            return true
        }

        let delta = pivot - position
        let direction = delta.normalized()
        let relative = velocity - body.surfaceVelocity(at: pivot)
        let stretch = max(0, delta.length - (tetherLength ?? 0))
        let tension = stretch > 0 ? max(0, 16 * stretch - dot(relative, direction) * 2.4) : 0
        toolAcceleration = direction * min(toolPower * 1.45, tension)
        toolTarget = pivot
        let acceleration = gravity(at: position) + toolAcceleration
        position += velocity * dt + acceleration * (0.5 * dt * dt)
        velocity += (acceleration + gravity(at: position) + toolAcceleration) * (0.5 * dt)
        energy = max(0, energy - dt * 0.68)
        airTime += dt

        let local = body.rotation.inverse.rotate(position - body.center)
        ride = EmberStrip(point: local)
        let radial = body.rotation.rotate(EmberStrip.outward(ride.angle))
        let tangent = body.rotation.rotate(EmberStrip.along(ride.angle))
        let motion = velocity - body.surfaceVelocity(at: position)
        ride.lift = dot(motion, radial)
        let across = body.rotation.rotate([1, 0, 0])
        ride.motion = [dot(motion, across), dot(motion, tangent)]
        // An oblique running start or a live edit can carry the pilot
        // into the arch. Slide along the same bounds used by rideStrip.
        if ride.radius > ceiling {
            position -= radial * (ride.radius - ceiling)
            velocity -= radial * max(0, ride.lift)
            ride.radius = ceiling
            ride.lift = min(0, ride.lift)
        }
        if abs(ride.x) > 1.7 {
            let edge: Float = ride.x < 0 ? -1.7 : 1.7
            position -= across * (ride.x - edge)
            velocity -= across * ride.motion.x
            ride.x = edge
            ride.motion.x = 0
        }
        normal = -radial
        strip = ride
        countermelody?.swing = trial
        return true
    }
}
