import Foundation

/// Inspector events travel with the controller sample. A movie therefore
/// has the same planetary fields and movement settings on replay.
struct FlightTuning: Codable, Equatable, Sendable {
    enum Property: String, CaseIterable, Codable, Sendable {
        case gravity, spin, orbitPeriod, orbitRadius, walkSpeed, jumpSpeed, steering, toolPower

        var perPlanet: Bool {
            switch self {
            case .gravity, .spin, .orbitPeriod, .orbitRadius: true
            case .walkSpeed, .jumpSpeed, .steering, .toolPower: false
            }
        }

        var range: ClosedRange<Float> {
            switch self {
            case .gravity: return 0...40
            case .spin: return -1.5...1.5
            case .orbitPeriod: return 8...180
            // Even the widest circles leave clearance between every pair.
            case .orbitRadius: return 0...2.5
            case .walkSpeed: return 1...12
            case .jumpSpeed: return 2...14
            case .steering: return 0...12
            case .toolPower: return 0...60
            }
        }
    }

    var property: Property
    var value: Float
    var planet: PlanetID = .meadow
}

extension FlightInput {
    /// Keep unbounded external axes and non-finite values out of the
    /// previous-input snapshot, even when a controller disconnects mid-tick.
    var sanitized: FlightInput {
        var sample = self
        sample.move.x = move.x.isFinite ? min(1, max(-1, move.x)) : 0
        sample.move.y = move.y.isFinite ? min(1, max(-1, move.y)) : 0
        sample.turn = turn.isFinite ? min(1, max(-1, turn)) : 0
        if let tune, !tune.value.isFinite || (tune.property == .orbitRadius && tune.planet == .eclipse) {
            sample.tune = nil
        }
        if let boost { sample.boost = boost.isFinite ? min(20, max(-20, boost)) : nil }
        if let airImpulse {
            sample.airImpulse = airImpulse.isFinite ? min(12, max(-12, airImpulse)) : nil
        }
        if let overtones, overtones == 0 || overtones > Flight.overtoneMask { sample.overtones = nil }
        return sample
    }
}

extension Flight {
    func value(for property: FlightTuning.Property, planet id: PlanetID = .meadow) -> Float {
        switch property {
        case .gravity: return planet(id).gravity
        case .spin: return planet(id).spin
        case .orbitPeriod: return planet(id).orbitPeriod
        case .orbitRadius: return planet(id).orbitRadius
        case .walkSpeed: return walkSpeed
        case .jumpSpeed: return jumpSpeed
        case .steering: return steering
        case .toolPower: return toolPower
        }
    }

    mutating func apply(_ tuning: FlightTuning) {
        guard tuning.value.isFinite else { return }
        let range = tuning.property.range
        let value = min(range.upperBound, max(range.lowerBound, tuning.value))
        let index = tuning.planet.rawValue
        switch tuning.property {
        case .gravity: planets[index].gravity = value
        case .spin: planets[index].spin = value
        case .orbitPeriod: planets[index].orbitPeriod = value
        case .orbitRadius: planets[index].adjustOrbit(to: value)
        case .walkSpeed: walkSpeed = value
        case .jumpSpeed: jumpSpeed = value
        case .steering: steering = value
        case .toolPower: toolPower = value
        }
    }
}
