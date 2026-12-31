import Foundation
import ShakerGeometry
import ShakerScene

/// A brief, wider look at Eclipse in the live portrait player. Keep this
/// out of the simulation, the replay camera and exported movies.
struct PortraitPass {
    private var handoff: (age: Float, arm: Vector3)?

    /// Observe every tick so a short swipe between draws still takes over.
    /// Once interrupted, stay on the shoulder for the rest of this jump.
    mutating func advance(_ f: Flight, turn: Float, pitch: Float) {
        guard f.checkpoint == .chime, f.guided else {
            handoff = nil
            return
        }
        if f.airTime == 0 {
            // A sideways or backward launch already has a large turn to
            // make. Leave the player's heading to the normal follow shot.
            let track = f.velocity - f.up * dot(f.velocity, f.up)
            if dot(f.forward, track) < 0.55 * track.length {
                handoff = (0, .zero)
                return
            }
        }
        if handoff == nil && (turn != 0 || pitch != 0) {
            // Turn with the pilot immediately, even during the ease back.
            // A fixed anchor can nearly double the speed of a pan.
            let v = arm(f)
            handoff = (f.airTime, [dot(v, f.right), dot(v, f.up), dot(v, f.forward)])
        }
    }

    private func arm(_ f: Flight) -> Vector3 {
        if let v = handoff?.arm { return f.right * v.x + f.up * v.y + f.forward * v.z }
        // Hang above Chime as the pilot pulls away. Drift forward with
        // the bent rays until Meadow rises in front of the rim.
        let start = f.planet(.eclipse).center + Vector3(15, 10, -11.5)
        let eye = start + Vector3(-6, -1, 1.5) * Flight.smooth(f.airTime - 1.10)
        return eye - (f.position + f.up * 0.78)
    }

    func shot(_ f: Flight, following follow: Camera, aspect: Float, pitch: Float = 0) -> Camera {
        guard aspect < 0.9, f.countermelody == nil, f.objective == .flyby else { return follow }
        let age = f.airTime
        let end = handoff?.age ?? age
        let enter = Flight.smooth((end - 0.10) / 1.20)
        // Continue the same easing curve on interruption. Two overlapping
        // fades would speed up the camera during the turn toward Meadow.
        let remaining = min(1, (3.16 - end) / 1.30)
        let speed = max(1 / 1.30, remaining / 0.85)
        let leave = Flight.smooth(remaining - (age - end) * speed)
        let amount = enter * leave * Flight.smooth((0.9 - aspect) / 0.29)
        guard amount > 0 else { return follow }

        let pilot = f.position + f.up * 0.78
        let near = follow.eye - pilot
        let far = arm(f)
        let boom = (near.normalized() * (1 - amount) + far.normalized() * amount).normalized(or: -f.forward)
        let eye = pilot + boom * (near.length * (1 - amount) + far.length * amount)

        // Bank the composition along the bright stream. Keep the suit
        // left of the disk and widen a little further on narrow phones.
        let bank = Quaternion(axis: -boom, radians: 0.53 * amount)
        let x = bank.rotate(cross(-boom, f.up).normalized(or: f.right))
        let y = cross(x, -boom)
        let fov: Float = min(1.94, 1.645 + max(0, 0.5 - aspect) * 2.08)
        var shift = (x * (aspect * 0.285) + y * 0.098) * (2 * tan(fov * 0.5))
        // Both ends of the transition must respond to the same swipe.
        if pitch != 0 {
            let right = cross(shift - boom, y).normalized(or: x)
            shift = Quaternion(axis: right, radians: -pitch).rotate(shift - boom) + boom
        }
        let shoulder = follow.forward + near.normalized()
        let aim = -boom + shoulder * (1 - amount) + shift * amount
        return Camera(eye: eye, target: eye + aim, up: follow.vertical * (1 - amount) + y * amount,
                      verticalFOV: follow.verticalFOV * (1 - amount) + fov * amount)
    }
}
