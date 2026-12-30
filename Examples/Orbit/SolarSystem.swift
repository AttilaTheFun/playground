import ShakerWorld

typealias Expedition = World<SolarSystem>

extension Flight: Simulation {
    static var tickRate: Int { 120 }
}

struct SolarSystem: Entity {
    var body: Flight { Flight() }
}
