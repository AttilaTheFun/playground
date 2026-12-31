import Foundation
import ShakerGeometry

extension OrbitMesh {
    mutating func animatingIslands(_ flight: Flight, time: Float, frustum: OrbitFrustum? = nil) {
        var nearest: FlightPlanet?
        var gap: Float = 3.6
        for p in flight.planets where p.id != .eclipse {
            let distance = (flight.position - p.center).length - p.radius
            var approach = distance
            if p.id == .ember && distance > 0 && distance < 8 {
                // Ember has a second walkable surface. Keep its moths in
                // view when the suit crosses from floor to ceiling and back.
                let local = p.rotation.inverse.rotate(flight.position - p.center)
                let angle = min(1.92, max(0.82, atan2(local.z, local.y)))
                let axis = EmberStrip.outward(angle)
                let depth = min(p.radius + EmberStrip.height, max(p.radius, dot(local, axis)))
                let track = axis * depth + Vector3(min(1.7, max(-1.7, local.x)), 0, 0)
                approach = min(distance, (local - track).length)
            }
            if approach < gap {
                nearest = p
                gap = approach
            }
            // Distant sails, birds and clock hands stay visible through a jump.
            guard distance < 26 || p.id == .meadow else { continue }
            if let frustum, !frustum.intersects(p.center, radius: Self.accentRadius(p, distance: distance)) {
                continue
            }
            islandAccents(p.id.rawValue, radius: p.radius, center: p.center, rotation: p.rotation,
                          distance: distance, time: time)
        }
        if let nearest {
            encounter(nearest, time: time, amount: Flight.smooth((3.6 - gap) / 2.8))
        }
    }

    /// These smaller motions are only visible beside one island at a time.
    mutating func encounter(_ body: FlightPlanet, time: Float, amount: Float) {
        guard amount > 0.02 else { return }
        let r = body.rotation
        let frame = IslandSite(body.center, up: r.rotate([0, 1, 0]), front: r.rotate([0, 0, 1]))
        switch body.id {
        case .meadow: garden(frame, radius: body.radius, time: time, amount: amount)
        case .frost: foxTracks(frame, radius: body.radius, time: time, amount: amount)
        case .tide: mantas(frame, radius: body.radius, time: time, amount: amount)
        case .ember: fireMoths(frame, radius: body.radius, time: time, amount: amount)
        case .chime: clockwork(frame, radius: body.radius, time: time, amount: amount)
        case .eclipse: break
        }
    }
}
