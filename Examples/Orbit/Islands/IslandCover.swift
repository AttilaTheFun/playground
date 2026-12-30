import ShakerGeometry

/// A small, immutable set of occupied half-metre cells in each island's
/// local coordinates. Build only on approach, from the authored mesh. The
/// camera keeps the same clearances when a rendering detail level changes.
enum IslandCover {
    private static let meadow = cells(.meadow)
    private static let frost = cells(.frost)
    private static let tide = cells(.tide)
    private static let ember = cells(.ember)
    private static let chime = cells(.chime)

    static func obstacles(_ id: PlanetID) -> [Vector3] {
        switch id {
        case .meadow: meadow
        case .frost: frost
        case .tide: tide
        case .ember: ember
        case .chime: chime
        case .eclipse: []
        }
    }

    private static func cells(_ id: PlanetID) -> [Vector3] {
        let radius = FlightPlanet.system[id.rawValue].radius
        let data = Islands.mesh(id.rawValue, radius: radius, detail: 1).data
        var seen: Set<Vector3> = []
        var cells: [Vector3] = []
        // Ignore ground detail below the suit's waist. Also sample the
        // center of each face to catch broad sails, roofs and cliff walls.
        let floor = (radius + 0.48) * (radius + 0.48)
        func add(_ v: Vector3) {
            guard v.lengthSquared > floor else { return }
            let cell: Vector3 = (v / 0.52).rounded(.toNearestOrEven) * 0.52
            if seen.insert(cell).inserted { cells.append(cell) }
        }
        func position(_ i: Int) -> Vector3 {
            [data[i].x, data[i].y, data[i].z]
        }
        for i in stride(from: 0, to: data.count, by: 9) {
            let a = position(i), b = position(i + 3), c = position(i + 6)
            add(a)
            add(b)
            add(c)
            add((a + b + c) / 3)
        }
        return cells
    }
}
