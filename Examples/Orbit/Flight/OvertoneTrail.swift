import Foundation
import ShakerGeometry

/// Local directions lead around the authored rocks, trees and arch. The
/// route rotates with the planet, just like the note at its far end.
struct OvertoneTrail: Codable, Equatable, Sendable {
    let planet: PlanetID
    var index: Int
    var returning = false

    static func path(_ planet: PlanetID) -> [Vector3] { paths[planet.rawValue] }

    private static let paths: [[Vector3]] = PlanetID.allCases.map { id in
        let turns: [Vector3]
        switch id {
        case .meadow:
            turns = [[0.4675, 0.8769, 0.1114], [0.7939, 0.5932, 0.1339],
                     [0.9559, 0.2642, 0.1286], [0.9905, -0.1333, -0.0331]]
        case .frost:
            turns = [[0.2511, 0.8156, -0.5214], [0.4095, 0.3303, -0.8504],
                     [0.4169, -0.2768, -0.8658], [0.3016, -0.7818, -0.5457],
                     [0.4009, -0.9010, -0.1660]]
        case .tide:
            turns = [[0.4555, 0.8900, -0.0196], [0.8108, 0.5843, -0.0349],
                     [0.9878, 0.1501, -0.0425]]
        case .ember:
            // Walk the floor through both portals, then round the
            // southern caldera. The shortcut past the side cuts basalt.
            turns = [[-0.0277, 0.8063, 0.5909], [-0.0450, 0.2776, 0.9596],
                     [-0.0440, -0.3445, 0.9378], [-0.1846, -0.8199, 0.5419],
                     [-0.1169, -0.9931, -0.0027], [0.4078, -0.8921, -0.1947]]
        case .chime:
            turns = [[0.6285, 0.7771, -0.0329], [0.9768, 0.2079, -0.0512]]
        case .eclipse: return []
        }
        guard let note = Flight.secretDirection(id) else { return [] }
        return [Vector3(0, 1, 0)] + turns.map { $0.normalized() } + [note]
    }

    func target(on body: FlightPlanet) -> Vector3 {
        let path = Self.path(planet)
        guard path.indices.contains(index) else { return body.beacon }
        return body.center + body.rotation.rotate(path[index]) * (body.radius + 0.72)
    }
}

extension Flight {
    /// The fifth clue waits for all four other notes. An unguided explorer
    /// can still discover Meadow's overtone on the very first walk.
    var clueWorld: PlanetID? {
        guard let id = ground, id != .eclipse, !inverted, trialWorld == nil,
              lit.contains(id), !secrets.contains(id) else { return nil }
        if id == .meadow {
            return secrets.count == 4 && (won || goal == .meadow) ? id : nil
        }
        return id == checkpoint ? id : nil
    }

    var canListen: Bool { trail != nil || clueWorld != nil }

    /// Encore carries saved notes even after a guided flight. Explore
    /// stays in this flight, so it can only offer a clue available now.
    func overtoneProgress(including earned: Set<PlanetID>) -> (count: Int, hint: String) {
        let found = secrets.union(earned)
        for id in [PlanetID.frost, .tide, .ember, .chime] where !found.contains(id) {
            let name = String(describing: id).capitalized
            return (found.count, "Choose Encore, light \(name)’s beacon, then pause to listen.")
        }
        if found.contains(.meadow) {
            return (found.count, "Your overtones reveal a guiding hand in every Countermelody trial.")
        }
        if clueWorld == .meadow {
            return (found.count, "Choose Explore, then pause on Meadow to listen for the last overtone.")
        }
        return (found.count, "Choose Encore, then pause to listen when you return to Meadow.")
    }

    mutating func listen(on id: PlanetID) {
        let body = planet(id)
        let here = body.rotation.inverse.rotate(position - body.center).normalized()
        let path = OvertoneTrail.path(id)
        guard let nearest = path.indices.max(by: { dot(here, path[$0]) < dot(here, path[$1]) }) else { return }
        // Arrive through the familiar clearing before looking for the
        // last note. The direct line from the flyby cuts across the mill.
        let first = id == .meadow && !won ? 0 : max(1, nearest)
        trail = OvertoneTrail(planet: id, index: first)
    }

    /// Brushing a spark after leaving the launch area joins the trail.
    /// Approaching an unlit beacon never changes the main route.
    mutating func followTrail(from before: Vector3) -> Bool {
        guard let id = ground else { return false }
        if let trail, trail.planet != id { self.trail = nil }
        let body = planet(id)
        let chest = position + normal * 0.72
        if trail == nil, id != .meadow, clueWorld == id, !canLaunch {
            let path = OvertoneTrail.path(id)
            for i in 1..<(path.count - 1) {
                let spark = body.center + body.rotation.rotate(path[i]) * (body.radius + 0.72)
                if (before - spark).length >= 0.95 && (chest - spark).length < 0.95 {
                    trail = OvertoneTrail(planet: id, index: i + 1)
                    return true
                }
            }
        }
        guard var leg = trail else { return false }
        let path = OvertoneTrail.path(id)
        if !leg.returning && secrets.contains(id) {
            leg.returning = true
            leg.index = path.count - 2
        } else if (leg.returning || leg.index > 1) && (position - body.beacon).length < 1.3 {
            trail = nil
            return true
        } else if (chest - leg.target(on: body)).length <= 0.55 {
            leg.index = min(path.count - 1, max(0, leg.index + (leg.returning ? -1 : 1)))
        } else {
            return false
        }
        trail = leg
        return true
    }
}
