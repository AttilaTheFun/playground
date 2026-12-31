import Foundation
import ShakerGeometry

enum PlanetID: Int, CaseIterable, Codable, Sendable {
    case meadow, frost, tide, ember, chime, eclipse
}

/// Prescribed circular paths keep the transfer windows open. The explorer
/// moves independently under the vector sum of the planets' gravitational fields.
struct FlightPlanet: Codable, Equatable, Sendable {
    let id: PlanetID
    var radius: Float
    var gravity: Float
    var spin: Float
    /// The authored orbit. Live inspector changes go through adjustOrbit.
    var orbitRadius: Float
    var orbitPeriod: Float
    var origin: Vector3
    private(set) var center: Vector3
    private(set) var velocity: Vector3
    private(set) var rotation = Quaternion.identity
    private(set) var angle: Float = 0
    private var phase: Float = 0
    private var adjustment: RadiusChange?

    /// The inspector sets a destination, not a new position. Retain both
    /// the current path and its rate through a drag, a reversal or a seek.
    private struct RadiusChange: Codable, Equatable, Sendable {
        var radius: Float
        var speed: Float = 0

        mutating func advance(toward target: Float, over dt: Float) {
            // Exact step of a critically damped spring. A coarser step in
            // the launch predictor follows the same path as the live ticks.
            let frequency: Float = 3
            let offset = radius - target
            let drift = speed + frequency * offset
            let damping = exp(-frequency * dt)
            radius = target + (offset + drift * dt) * damping
            speed = (speed - frequency * drift * dt) * damping
        }
    }

    var beacon: Vector3 { center + Vector3(0, radius, 0) }
    /// Live center of the circular path, including a radius change in progress.
    var pivot: Vector3 { origin - Vector3(0, 0, adjustment?.radius ?? orbitRadius) }

    init(_ id: PlanetID, _ origin: Vector3, radius: Float, gravity: Float, spin: Float,
         orbitRadius: Float, orbitPeriod: Float) {
        self.id = id
        self.origin = origin
        self.center = origin
        self.radius = radius
        self.gravity = gravity
        self.spin = spin
        self.orbitRadius = orbitRadius
        self.orbitPeriod = orbitPeriod
        velocity = [orbitRadius * (2 * .pi / orbitPeriod), 0, 0]
    }

    mutating func adjustOrbit(to radius: Float) {
        guard id != .eclipse, radius != orbitRadius else { return }
        if adjustment == nil { adjustment = RadiusChange(radius: orbitRadius) }
        orbitRadius = radius
    }

    mutating func advance(_ dt: Float) {
        let tau = 2 * Float.pi
        let rate = tau / max(orbitPeriod, 1)
        phase = (phase + rate * dt).truncatingRemainder(dividingBy: tau)
        angle = (angle + spin * dt).truncatingRemainder(dividingBy: tau)
        rotation = Quaternion(axis: [0, 1, 0], radians: angle)
        let s = sin(phase), c = cos(phase)
        if var change = adjustment {
            change.advance(toward: orbitRadius, over: dt)
            adjustment = abs(change.radius - orbitRadius) < 0.00001 && abs(change.speed) < 0.00005 ? nil : change
        }
        let path = Vector3(s, 0, c - 1)
        let distance = adjustment?.radius ?? orbitRadius
        center = origin + path * distance
        velocity = Vector3(c, 0, -s) * (distance * rate)
        // A jumper inherits the motion of the changing orbit as well as
        // its ordinary tangent and the rotation at their feet.
        if let adjustment { velocity += path * adjustment.speed }
    }

    func surfaceVelocity(at point: Vector3) -> Vector3 {
        velocity + cross([0, spin, 0], point - center)
    }

    func acceleration(at point: Vector3) -> Vector3 {
        let ray = center - point
        let r2 = radius * radius
        let distance2 = max(r2, ray.lengthSquared)
        return ray * (gravity * r2 / (distance2 * distance2.squareRoot()))
    }

    static let system: [FlightPlanet] = [
        FlightPlanet(.meadow, .zero, radius: 9, gravity: 9.81, spin: 0.058, orbitRadius: 0.8, orbitPeriod: 49),
        FlightPlanet(.frost, [0, 11, -19], radius: 5.4, gravity: 12, spin: -0.12, orbitRadius: 1.4, orbitPeriod: 29),
        FlightPlanet(.tide, [17, 15, -30], radius: 7, gravity: 9, spin: 0.09, orbitRadius: 1, orbitPeriod: 38),
        FlightPlanet(.ember, [35, 13, -19], radius: 6.2, gravity: 11, spin: -0.08, orbitRadius: 1, orbitPeriod: 43),
        FlightPlanet(.chime, [33, 8, 1], radius: 5.8, gravity: 10, spin: 0.13, orbitRadius: 1, orbitPeriod: 32),
        FlightPlanet(.eclipse, [17, 7, 9], radius: 4.2, gravity: 22, spin: -0.22, orbitRadius: 0, orbitPeriod: 60),
    ]
}
