import Foundation
import ShakerGeometry

/// A conservative collision surface for the arch, in Ember's rotating
/// local frame. The pilot walks the inner tunnel or around its shoulders.
enum FlightArch {
    static let entrance: Float = 0.78
    static let exit: Float = 1.96
    static let inside: Float = 1.65
    static let outside: Float = 4.35

    struct Hit {
        var point: Vector3
        var normal: Vector3
        var slide: Vector3 = .zero
    }

    static func roof(at x: Float, radius: Float) -> Float {
        radius + 5.15 - max(0, abs(x) - 1.8) * 1.22
    }

    static func contact(from before: Vector3, to point: Vector3, up: Vector3,
                        radius: Float, airborne: Bool) -> Hit? {
        let feet = EmberStrip(point: point)
        let x = abs(feet.x)
        guard x < outside, feet.angle > entrance, feet.angle < exit else { return nil }
        let height = roof(at: x, radius: radius)
        if feet.radius >= height { return nil }
        let old = EmberStrip(point: before)
        let radial = EmberStrip.outward(feet.angle)
        let sign: Float = feet.x >= 0 ? 1 : -1
        let across = Vector3(sign, 0, 0)
        // The prior point is expressed in the current rotating frame.
        // Leave a small contact band so spin cannot turn a roof slide into
        // an inside hit on the next tick.
        if airborne && old.radius >= roof(at: old.x, radius: radius) - 0.2 {
            // A falling player hitting the outside slides toward the
            // nearest open end instead of falling through the roof.
            let side: Float = feet.angle < (entrance + exit) / 2 ? -1 : 1
            return Hit(point: radial * height + across * x, normal: radial,
                       slide: EmberStrip.along(feet.angle) * side)
        }
        let headroom = max(0, min(1, dot(up, radial))) * 1.46
        let limit = radius + EmberStrip.height - headroom
        let inner = airborne ? min(inside, 2.04 - max(0, dot(across, up)) * 1.38) : inside
        if x <= inner && feet.radius <= limit { return nil }
        if old.angle < entrance + 0.002 || old.angle > exit - 0.002 {
            let front = old.angle < entrance + 0.002
            let angle = front ? entrance : exit
            return Hit(point: EmberStrip.outward(angle) * feet.radius + across * x,
                       normal: EmberStrip.along(angle) * (front ? -1 : 1))
        }
        if x <= inner {
            return Hit(point: radial * limit + across * x, normal: -radial)
        }
        let tunnel = abs(old.x) < 2.4
        let edge = tunnel ? inner : outside
        let airHeight = tunnel ? min(feet.radius, limit) : feet.radius
        let contact = airborne ? airHeight : (radius * radius - edge * edge).squareRoot()
        return Hit(point: radial * contact + across * edge, normal: tunnel ? -across : across)
    }
}

extension Flight {
    /// The inset waypoint keeps a player on the outside of the wall
    /// moving around its near end before turning into the opening.
    var caveApproach: Vector3 {
        let world = planet(.ember)
        let local = world.rotation.inverse.rotate(position - world.center)
        if abs(local.x) > FlightArch.inside && EmberStrip(point: local).angle > 0.48 {
            return world.center + world.rotation.rotate(EmberStrip.outward(0.54)) * world.radius
        }
        return caveEntrance
    }

    mutating func deflectArch(from before: Vector3) {
        let body = planet(.ember)
        let offset = position - body.center
        guard offset.lengthSquared < 14 * 14 else { return }
        let inverse = body.rotation.inverse
        guard let hit = FlightArch.contact(from: inverse.rotate(before - body.center),
                                           to: inverse.rotate(offset), up: inverse.rotate(up),
                                           radius: body.radius, airborne: true) else { return }
        position = body.center + body.rotation.rotate(hit.point)
        let surface = body.surfaceVelocity(at: position)
        let normal = body.rotation.rotate(hit.normal)
        let slide = body.rotation.rotate(hit.slide)
        velocity -= normal * min(0, dot(velocity - surface, normal))
        if hit.slide != .zero {
            let side = cross(normal, slide)
            let relative = velocity - surface
            let along = dot(relative, slide)
            velocity -= side * (dot(side, relative) * 0.1)
            velocity += slide * (min(3.25, max(2.5, along)) - along)
        }
    }
}
