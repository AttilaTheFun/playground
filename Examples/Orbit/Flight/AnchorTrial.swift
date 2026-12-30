import Foundation
import ShakerGeometry

/// Hold still relative to the ice, then let go on the bright beat. The
/// player may wait through another cycle without losing a completed plate.
struct AnchorTrial: Codable, Equatable, Sendable {
    var completed = 0
    var held: Float = 0
    private static let pads: [Vector3] = [
        [0.42, 0.82, -0.46], [-0.54, 0.78, -0.34], [0.12, 0.84, 0.54],
    ]

    var pulse: Float { held.truncatingRemainder(dividingBy: 1.8) }
    var ready: Bool { (0.72...1.19).contains(pulse) }
    var progress: Float { min(1, pulse / 0.72, max(0, (1.8 - pulse) / 0.61)) }
    var finished: Bool { completed == Self.pads.count }

    func rings(in flight: Flight) -> [TrialRing] {
        let frost = flight.planet(.frost)
        return Self.pads.enumerated().map { index, pad in
            let up = frost.rotation.rotate(pad.normalized())
            return TrialRing(center: frost.center + up * (frost.radius + 0.08), normal: up,
                             radius: 1.06, active: index == completed, complete: index < completed,
                             tool: .anchor)
        }
    }

    func touching(_ flight: Flight) -> Bool {
        guard flight.ground == .frost && !finished else { return false }
        let ring = rings(in: flight)[completed]
        return (flight.position - ring.center).length < ring.radius
    }

    /// A high-speed brush can touch the rim for only one frame. Invite
    /// a press when the current glide will carry the pilot onto the plate.
    /// A quick player may still anchor immediately on contact.
    func inviting(_ flight: Flight) -> Bool {
        guard touching(flight) else { return false }
        if held > 0 || flight.toolTarget != nil { return true }
        let ring = rings(in: flight)[completed]
        let drift = flight.velocity - flight.planet(.frost).surfaceVelocity(at: ring.center)
        let offset = flight.position - ring.center
        return (offset + drift * 0.18).length <= ring.radius || offset.length <= 0.68 * ring.radius
    }

    func hint(in flight: Flight) -> String {
        guard inviting(flight) else {
            if flight.toolTarget != nil { return "Release Anchor to skate" }
            return "Skate to plate \(completed + 1) of 3"
        }
        if ready { return "Release Anchor now" }
        return held > 0 ? "Keep holding for the pulse" : "Hold Anchor against the wind"
    }
}

extension Flight {
    func iceWind(on frost: FlightPlanet) -> Vector3 {
        let t = countermelody?.elapsed ?? 0
        let local = Vector3(3.9 + 1.1 * sin(t * 0.88), 0, 2.6 * cos(t * 1.65))
        let wind = frost.rotation.rotate(local)
        return wind - normal * dot(wind, normal)
    }

    mutating func playIce(_ input: FlightInput, dt: Float) -> Bool {
        guard var ice = countermelody?.ice else { return false }
        let onPlate = ice.touching(self)
        operate(FlightInput(action: input.action, tool: .anchor), dt: dt)
        if input.action && onPlate && toolTarget != nil {
            ice.held += dt
        } else {
            if !input.action && onPlate && ice.ready { ice.completed += 1 }
            ice.held = 0
        }
        countermelody?.ice = ice
        return true
    }
}
