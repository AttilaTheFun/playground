import ShakerGeometry

extension Flight {
    /// Five low bits in planet order. Eclipse has no hidden overtone.
    static let overtoneMask: UInt8 = (1 << PlanetID.eclipse.rawValue) - 1

    static func notes(in mask: UInt8) -> Set<PlanetID> {
        Set(PlanetID.allCases.filter { mask & overtoneMask & (1 << $0.rawValue) != 0 })
    }

    static func mask(for notes: Set<PlanetID>) -> UInt8 {
        notes.reduce(0) { $0 | (1 << $1.rawValue) } & overtoneMask
    }

    /// Hidden overtones sit in clearings on the far side of each walkable
    /// world. They ride the planet's spin and survive checkpoint restores.
    static func secretDirection(_ id: PlanetID) -> Vector3? {
        let local: Vector3
        switch id {
        case .meadow, .ember, .chime: local = [0.85, -0.45, -0.30]
        case .frost: local = [0.744, -0.654, -0.14]
        case .tide: local = [0.947, -0.299, -0.118]
        case .eclipse: return nil
        }
        return local.normalized()
    }

    func secretLocation(_ id: PlanetID) -> Vector3? {
        guard !secrets.contains(id), let note = Self.secretDirection(id) else { return nil }
        let world = planet(id)
        return world.center + world.rotation.rotate(note) * (world.radius + 0.9)
    }

    var allSecrets: Bool { secrets.count == PlanetID.allCases.count - 1 }

    var secretProximity: Float {
        guard let id = ground, !inverted, let note = secretLocation(id) else { return 0 }
        let distance = (note - position - normal * 0.9).length
        return Self.smooth((8 - distance) / 7)
    }

    mutating func listenForOvertones() {
        if let id = ground, !inverted, let note = secretLocation(id),
           (position + normal * 0.9 - note).length < 1.25 {
            secrets.insert(id)
            lastDiscovery = id
            discoveryAge = 0
        } else {
            discoveryAge += Self.dt
        }
    }
}
