import Foundation
import ShakerGeometry
import ShakerScene

/// A shot can be sampled at any playhead without running a camera simulation.
enum FollowCamera {
    static func shot(_ state: Flight, aspect: Float, intro: Float, pitch: Float, time: Float) -> Camera {
        let opening = Flight.smooth(intro)
        let tall = max(0, min(1, (1 - aspect) * 1.9))
        // Air time resets on contact. Ease back in as the suit settles.
        let settling = Flight.smooth(1 - state.landingAge / 0.35)
        let flying = max(settling, min(1, max(0, state.airTime * 1.6)))
        // Orbit a little farther around Meadow in portrait. This brings the
        // observatory back into frame and separates the visor from Frost.
        let portrait = Flight.smooth((1.055 - aspect) / 0.095)
        func frame(_ travel: Float, _ title: Float) -> Float {
            travel * (1 - opening) + title * opening
        }
        let rise = frame(2.36 + 0.28 * tall + 0.46 * flying, 1.41 + 0.33 * portrait)
        let back = frame(4.4 + 0.65 * tall + 0.68 * flying, 3.17 - 0.12 * portrait)
        let fov = frame(0.99 + 0.33 * tall + 0.08 * flying, 0.93 + 0.57 * portrait)
        let pan = opening * (0.13 + 0.28 * portrait + (0.085 - 0.055 * portrait) * sin(time * 0.21))
        let forward = Quaternion(axis: state.up, radians: pan).rotate(state.forward)
        let shoulder = frame(0.7 - 0.44 * tall, 0)
        let desired = state.position - forward * back + state.up * rise + state.right * shoulder
        let home = state.ground == .meadow || (state.ground == nil && state.checkpoint == .meadow)
        let horizon: Float = home ? 0.19 + 0.13 * flying : 0.32
        let angle = frame(horizon + pitch, 0.138 - 0.13 * portrait)
        let swing = opening * ((1 - portrait) * min(0.4, 0.208 * aspect) + 0.05 * portrait)
        let yaw = Quaternion(axis: state.up, radians: swing).rotate(forward)
        let direction = yaw * cos(angle) - state.up * sin(angle)
        let shot = Camera(eye: desired, target: desired + direction, up: state.up, verticalFOV: fov)
        let clear = avoidingScenery(state, shot, pitch: pitch, opening: opening)
        if state.won {
            // Hold through the completion card. Explore advances the world
            // clock again, handing the view back to the player's controls.
            let age = Float(state.dawnTicks) * Flight.dt
            let hold = 1 - Flight.smooth((age - 5.18) / 1.20)
            if hold > 0 { return finale(state, clear, tall: tall, hold: hold) }
        }
        return throughArch(state, clear, pitch: pitch, fov: fov)
    }

    /// Swing round the courier to reveal the observatory. Follow an arc
    /// about the suit so the lens never passes through it.
    private static func finale(_ state: Flight, _ travel: Camera, tall: Float, hold: Float) -> Camera {
        let meadow = state.planet(.meadow)
        let home = state.position - meadow.beacon
        let influence = Flight.smooth((4 - home.length) / 2.5) * hold
        let reveal = Flight.smooth(state.dawn / 0.28) * influence
        guard reveal > 0 else { return travel }
        let up = Vector3(0, 1, 0)
        let feet = state.position
        let dome = IslandSite.observatory(radius: meadow.radius).point(0, 1.8, 0)
        let away = feet - meadow.center - meadow.rotation.rotate(dome)
        let line = Vector3(away.x, 0, away.z).normalized()
        let offset = travel.eye - feet
        let boom = Vector3(offset.x, 0, offset.z)
        let side: Float = 0.53 - 0.24 * tall
        func yaw(_ from: Vector3, _ to: Vector3) -> Float {
            atan2(cross(from, to).y, dot(from, to))
        }
        var turn = (yaw(boom, line) - side) * reveal
        if let start = state.dawnForward {
            // Automatic look can turn the suit through ±π during the shot.
            // Choose the arc once in Meadow's coordinates and ease off the
            // moving shoulder before the pilot can turn the other way.
            let incoming = Vector3(-start.x, 0, -start.z)
            let destination = Vector3(-dome.x, 0, -dome.z)
            let adjust = yaw(boom, meadow.rotation.rotate(incoming))
            let correction = yaw(meadow.rotation.rotate(destination), line)
            let settled = Flight.smooth(Float(state.dawnTicks) * Flight.dt / 0.48)
            turn = adjust * settled * influence + (yaw(incoming, destination) + correction - side) * reveal
        }
        let arc = Quaternion(axis: up, radians: turn)
        let boomLength = boom.length * (1 - reveal) + (4.78 - 0.72 * tall) * reveal
        let eye = feet + arc.rotate(boom.normalized()) * boomLength + up * (offset.y * (1 - reveal) + 1.74 * reveal)
        let gaze = Quaternion(axis: up, radians: side * 0.29).rotate(-boom.normalized())
        let blend = travel.forward * (1 - reveal) + (gaze + up * 0.02) * reveal
        let direction = arc.rotate(blend.normalized())
        let vertical = (travel.up * (1 - reveal) + up * reveal).normalized()
        let fov = travel.verticalFOV * (1 - reveal) + (1.10 + 0.16 * tall) * reveal
        return Camera(eye: eye, target: eye + direction, up: vertical, verticalFOV: fov)
    }

    /// The Flight contact point transfers between the floor and ceiling
    /// before the suit finishes rolling. Let the scarf and boots clear the
    /// stone as they swing through, then settle the soles onto the rail.
    static func pilotOrigin(_ state: Flight) -> Vector3 {
        guard let ride = state.strip else { return state.position }
        let ceiling = state.planet(.ember).radius + EmberStrip.height
        let upright = dot(state.up, state.normal)
        let tilt = max(0, 1 - upright * upright).squareRoot()
        let clearance = max(0.24 * tilt, 0.84 * tilt - 0.4 * upright)
        return state.position + state.normal * max(0, ride.radius - ceiling + clearance)
    }

    /// Keep the shot continuous under both sideways motion and a 360° pan.
    /// Each solid gradually pushes the lens closer and up over the shoulder
    /// as it enters the sight line. Full travel returns at the same rate.
    private static func avoidingScenery(_ state: Flight, _ shot: Camera, pitch: Float, opening: Float) -> Camera {
        guard opening < 1 else { return shot }
        let focus = state.position + state.up * 0.87
        let length = (shot.eye - focus).length
        let closest: Float = 1.93
        guard length > closest else { return shot }
        let arm = (shot.eye - focus) / length
        let midpoint = (focus + shot.eye) * 0.5
        var pull: Float = 0
        for world in state.planets where world.id != .eclipse {
            // Allow for Ember's five-metre roof and the soft shoulder margin.
            let reach = world.radius + 7 + 0.5 * length
            guard (midpoint - world.center).lengthSquared < reach * reach else { continue }
            // An outgoing jump can drag the lens below the last planet's
            // horizon. Keep the ground solid and ease forward before contact.
            let shortage = world.radius + 0.6 - (shot.eye - world.center).length
            if shortage > 0 {
                let correction = shortage * shortage / (shortage + 0.35)
                pull = max(pull, min(length - closest, correction))
            }
            let inverse = world.rotation.inverse
            let start = inverse.rotate(focus - world.center)
            let direction = inverse.rotate(arm)
            for cell in IslandCover.obstacles(world.id) {
                let delta = cell - start
                let t = dot(delta, direction)
                guard t > -0.15, t < length + 0.78 else { continue }
                let gap = (delta - direction * t).lengthSquared
                guard gap < 1.62 * 1.62 else { continue }
                let side = Flight.smooth((1.62 - gap.squareRoot()) / 1.53)
                let back = Flight.smooth((t + 0.15) / 1.58)
                pull = max(pull, (length - max(closest, t - 0.78)) * side * back)
            }
        }
        pull *= 1 - opening
        guard pull > 0 else { return shot }
        let amount = pull / (length - closest)
        let eye = shot.eye - arm * pull + state.up * (amount * 1.12)
        let aim = looking(from: eye, at: focus, state, pitch: pitch)
        let direction = (shot.forward * (1 - amount) + aim * amount).normalized()
        return Camera(eye: eye, target: eye + direction, up: shot.up, verticalFOV: shot.verticalFOV + amount * 0.175)
    }

    /// Preserve manual look input on the close camera without tipping it
    /// over the vertical when a wall is immediately behind the traveler.
    private static func looking(from eye: Vector3, at point: Vector3, _ state: Flight, pitch: Float,
                                vertical: Vector3? = nil) -> Vector3 {
        let up = vertical ?? state.up
        let sight = point - eye
        let height = dot(sight, up)
        let level = sight - up * height
        let angle = min(1.4, max(-1.4, atan2(height, level.length) - pitch))
        return level.normalized(or: state.forward) * cos(angle) + up * sin(angle)
    }

    private static func throughArch(_ state: Flight, _ outside: Camera, pitch: Float, fov: Float) -> Camera {
        let ember = state.planet(.ember)
        func local(_ point: Vector3) -> Vector3 { ember.rotation.inverse.rotate(point - ember.center) }
        let p = local(state.position)
        guard abs(p.x) < 2.5, p.length < ember.radius + 5 else { return outside }
        // The passage curves about local X. Start the dolly before either
        // mouth of the arch so a shoulder never has to cut through a jamb.
        let theta = atan2(p.z, p.y)
        let along = Flight.smooth((theta - 0.28) / 0.42) * Flight.smooth((2.38 - theta) / 0.40)
        let across = Flight.smooth((2.5 - abs(p.x)) / 0.75)
        // A high approach can graze the top edge of the opening. Wait for
        // the pilot to descend before pulling the camera under the roof.
        let arriving = state.guided && state.goal == .ember
        let ceiling = ember.radius + EmberStrip.height
        let arrival = Flight.smooth((ceiling - p.length) / (EmberStrip.height - 0.16))
        let weight = along * across * (arriving ? arrival : Flight.smooth(ember.radius + 5 - p.length))
        guard weight > 0 else { return outside }
        let follow = state.position - state.forward * 2.85 + state.up * 1.66 + state.right * 0.18
        let q = local(follow)
        let yz = Vector3(0, q.y, q.z)
        let radius = min(ceiling - 0.35, max(ember.radius + 0.4, yz.length))
        let rail = Vector3(min(1.76, max(-1.76, q.x)), 0, 0) + yz.normalized() * radius
        let anchor = ember.center + ember.rotation.rotate(rail)
        let eye = outside.eye * (1 - weight) + anchor * weight
        // Looking away from a side wall can compress the boom nearly
        // vertically. Lift it toward a bird’s-eye view without crossing a rib.
        let room = dot(state.position - anchor, state.forward)
        let wall = Flight.smooth((1.26 - room) / 1.12) * weight
        let axis = ember.rotation.rotate([1, 0, 0])
        let lift = state.up - axis * dot(state.up, axis)
        let extra = max(0, 2.82 - dot(anchor - state.position, state.up))
        let perch = eye + lift * (extra * wall)
        let vertical = (state.up + state.forward * (1.42 * wall)).normalized()
        let focus = pilotOrigin(state) + state.up * 0.78
        let target = looking(from: perch, at: focus, state, pitch: pitch, vertical: vertical)
        let aim = (outside.forward * (1 - weight) + target * weight).normalized(or: state.forward)
        let angle = outside.verticalFOV * (1 - weight) + (fov + 0.20) * weight
        return Camera(eye: perch, target: perch + aim, up: vertical, verticalFOV: angle)
    }
}
