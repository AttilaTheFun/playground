import Foundation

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
