import Foundation
import ShakerGeometry

/// The underside of Ember's volcanic arch is a section of a cylinder.
/// Width runs along local X. Angle increases from the pole toward local +Z.
struct EmberStrip: Codable, Equatable, Sendable {
    static let height: Float = 3.8
    static let entrance: Float = 1
    static let bell: Float = 1.60
    var x: Float
    var angle: Float
    var radius: Float
    var lift: Float = 0
    var motion = SIMD2<Float>.zero
    var attached = false

    init(point: Vector3) {
        x = point.x
        angle = atan2(point.z, point.y)
        radius = (point.y * point.y + point.z * point.z).squareRoot()
    }

    var canLatch: Bool { abs(x) <= 1.68 && (0.82...1.18).contains(angle) }
    var speed: Float { (motion.x * motion.x + motion.y * motion.y).squareRoot() }

    static func outward(_ angle: Float) -> Vector3 { [0, cos(angle), sin(angle)] }
    static func along(_ angle: Float) -> Vector3 { [0, -sin(angle), cos(angle)] }
}

extension Flight {
    var inverted: Bool { strip != nil }
    var onStrip: Bool { strip?.attached == true }

    var caveEntrance: Vector3 {
        let ember = planet(.ember)
        return ember.center + ember.rotation.rotate(EmberStrip.outward(EmberStrip.entrance)) * ember.radius
    }

    private var bellAngle: Float { trialWorld == .ember ? TetherTrial.bell : EmberStrip.bell }

    var ceilingBell: Vector3? {
        guard !emberBell else { return nil }
        let ember = planet(.ember)
        let ceiling = ember.radius + EmberStrip.height
        return ember.center + ember.rotation.rotate(EmberStrip.outward(bellAngle)) * (ceiling - 0.95)
    }

    var latchPoint: EmberStrip? {
        guard (goal == .ember && countermelody == nil || trialWorld == .ember) &&
            ground == .ember && !emberBell && strip == nil else { return nil }
        let ember = planet(.ember)
        let contact = EmberStrip(point: ember.rotation.inverse.rotate(position - ember.center))
        return contact.canLatch ? contact : nil
    }

    /// While the tether pulls toward the ceiling, its guide constrains
    /// lateral motion. The axial force competes with all six gravity fields.
    mutating func rideStrip(_ stick: SIMD2<Float>, dt: Float, drop: Bool, assist: Bool) {
        guard var ride = strip else { return }
        let ember = planet(.ember)
        let ceiling = ember.radius + EmberStrip.height
        let across = ember.rotation.rotate([1, 0, 0])
        let radial = ember.rotation.rotate(EmberStrip.outward(ride.angle))
        let tangent = ember.rotation.rotate(EmberStrip.along(ride.angle))
        normal = -radial
        if drop {
            strip = nil
            ground = nil
            normal = radial
            airTime = 0
            velocity = ember.surfaceVelocity(at: position) - radial * 1.7
                + (across * ride.motion.x + tangent * ride.motion.y) * 0.38
            release()
            return
        }
        tool = .anchor
        if !ride.attached {
            airTime += dt
            // Pull off-center grabs toward the inlay while the pilot
            // rolls. Leave room for the helmet beside the basalt walls.
            let middle = min(0.42, max(-0.42, ride.x))
            let previousFloor = (ember.radius * ember.radius - ride.x * ride.x).squareRoot()
            ride.x += min(4 * dt, max(-4 * dt, middle - ride.x))
            let floor = (ember.radius * ember.radius - ride.x * ride.x).squareRoot()
            ride.radius += floor - previousFloor
            // The powered strip must lift even if a live edit increases
            // the local field while the explorer is already attached.
            let field = gravity(at: position)
            toolAcceleration = radial * max(28, 6 - dot(field, radial))
            let a = dot(toolAcceleration + field, radial)
            ride.radius += ride.lift * dt + a * (0.5 * dt * dt)
            ride.radius = max(floor, ride.radius)
            ride.lift += a * dt
            if ride.radius >= ceiling {
                ride.radius = ceiling
                ride.lift = 0
                ride.attached = true
                ground = .ember
                airTime = 0
                landingAge = 0
            }
        } else {
            toolAcceleration = .zero
            var ahead = (forward - normal * dot(forward, normal)).normalized(or: tangent)
            // Holding forward through the flip follows the inlay even
            // while the pilot rolls. A turn or lateral input steers freely.
            if assist && !emberBell && stick.y > 0 && abs(stick.x) < 0.08 {
                let arc = ceiling * (bellAngle - ride.angle)
                let toBell = (tangent * arc - across * ride.x).normalized(or: tangent)
                if dot(ahead, toBell) > 0.1 { ahead = (ahead + toBell * 3).normalized(or: tangent) }
            }
            let wish = ahead * stick.y + cross(ahead, normal) * stick.x
            let target = SIMD2(dot(wish, across), dot(wish, tangent)) * 4.6
            let delta = target - ride.motion
            let length = (delta.x * delta.x + delta.y * delta.y).squareRoot()
            ride.motion += delta * min(1, 26 * dt / max(0.001, length))
            let x = ride.x + ride.motion.x * dt
            let angle = ride.angle + ride.motion.y * dt / ceiling
            ride.x = min(1.7, max(-1.7, x))
            ride.angle = min(1.90, max(0.84, angle))
            if trialWorld == .ember && countermelody?.swing.crossed != true {
                ride.angle = min(TetherTrial.edge, ride.angle)
            }
            if x != ride.x { ride.motion.x = 0 }
            if angle != ride.angle { ride.motion.y = 0 }
            walkDistance += ride.speed * dt
            let arc = ceiling * (ride.angle - bellAngle)
            if ride.x * ride.x + arc * arc <= 1.15 * 1.15 { emberBell = true }
        }

        let outward = ember.rotation.rotate(EmberStrip.outward(ride.angle))
        let along = ember.rotation.rotate(EmberStrip.along(ride.angle))
        position = ember.center + across * ride.x + outward * ride.radius
        velocity = ember.surfaceVelocity(at: position) + outward * ride.lift
            + across * ride.motion.x + along * ride.motion.y
        normal = -outward
        toolTarget = ember.center + across * ride.x + outward * ceiling
        strip = ride
    }
}
