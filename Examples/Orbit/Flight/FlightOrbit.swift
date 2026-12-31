import Foundation
import ShakerGeometry

enum FlightLoss: String, Codable, Sendable {
    case drift, eclipse, missedFlyby, missedGate
}

extension Flight {
    /// The instantaneous two-body ellipse classifies a local orbit but
    /// never drives motion. The integrator still sums every world, so a
    /// neighbour or a device can bend an orbit or pull the pilot free.
    func localOrbit() -> PlanetID? {
        var strongest: Float = 0
        var owner: PlanetID?
        for body in planets where body.id != .eclipse {
            let radius = position - body.center
            let r = radius.length
            guard r > body.radius && r < 3 * body.radius else { continue }
            let mu = body.gravity * body.radius * body.radius
            let strength = mu / (r * r)
            guard strength > strongest else { continue }
            let relative = velocity - body.velocity
            let energy = 0.5 * relative.lengthSquared - mu / r
            guard energy < 0 else { continue }
            let h2 = cross(radius, relative).lengthSquared
            let eccentricity = max(0, 1 + 2 * energy * h2 / (mu * mu)).squareRoot()
            let periapsis = h2 / (mu * (1 + eccentricity))
            let apoapsis = -mu * (1 + eccentricity) / (2 * energy)
            guard periapsis > body.radius && apoapsis < 3 * body.radius else { continue }
            strongest = strength
            owner = body.id
        }
        return owner
    }

    var recoveryHint: String? {
        guard recoveryAge < 2 && canLaunch else { return nil }
        switch lastLoss {
        case .drift: return "Back at the beacon. Jump to try again"
        case .eclipse: return "Eclipse caught you. Coast through the turn"
        case .missedFlyby: return "Missed the swing. Jump from Chime again"
        case .missedGate: return "Missed the ring. Jump from Chime again"
        case nil: return nil
        }
    }
}
