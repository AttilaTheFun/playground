import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

@Test func changingTheOrbitMovesTheSurfaceContinuouslyAndPreservesItsVelocity() throws {
    var moon = FlightPlanet.system[PlanetID.frost.rawValue]
    moon.advance(moon.orbitPeriod / 2)
    let atRest = moon
    moon.adjustOrbit(to: 2.5)
    #expect(moon.center == atRest.center && moon.velocity == atRest.velocity)
    moon.advance(Flight.dt)
    #expect((moon.center - atRest.center).length < 0.01)
    moon.advance(0.3)
    let oldVelocity = moon.velocity
    let spot = moon.center
    #expect(abs(oldVelocity.z) > 1)
    moon.adjustOrbit(to: 0)
    #expect(moon.velocity == oldVelocity && moon.center == spot)
    let probe: Float = 0.001
    moon.advance(probe)
    #expect(((moon.center - spot) / probe - oldVelocity).length < 0.04)
    let pole = moon.center + Vector3(0, moon.radius, 0)
    #expect(moon.surfaceVelocity(at: pole) == moon.velocity)

    // The arch predictor samples a coarser clock than the running game.
    var prediction = moon
    for _ in 0..<16 { prediction.advance(1.0 / 16) }
    for _ in 0..<Flight.tickRate { moon.advance(Flight.dt) }
    #expect((moon.center - prediction.center).length < 0.001)
    #expect((moon.velocity - prediction.velocity).length < 0.001)
    for _ in 0..<(6 * Flight.tickRate) { moon.advance(Flight.dt) }
    #expect(moon.center == moon.origin && moon.velocity == .zero)
}

@Test func changingOrbitKeepsTheRiderAndReplaysAMovingCheckpoint() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for _ in 0..<204 { world.advance(.init()) }
    world.advance(.init(tune: .init(property: .orbitRadius, value: 2.5)))
    for _ in 0..<75 { world.advance(.init()) }
    let during = world.state
    let planet = during.planet(.meadow)
    #expect(during.ground == .meadow && (during.position - planet.beacon).length < 0.001)
    #expect((during.velocity - planet.surfaceVelocity(at: during.position)).length < 0.001)
    let copy = try JSONDecoder().decode(Flight.self, from: JSONEncoder().encode(during))
    let resumed = Expedition(clock: .init(.manual)) { SolarSystem() }
    resumed.restore(copy)
    for _ in 0..<210 { world.advance(.init()); resumed.advance(.init()) }
    let final = world.state
    #expect(resumed.state == final)
    let take = try FlightArchive.read(FlightArchive(world.recording).data())
    let playback = Expedition(clock: .init(.manual)) { SolarSystem() }
    try playback.load(take)
    playback.seek(to: take.duration)
    #expect(playback.state == final)
    playback.seek(to: during.tick)
    #expect(playback.state == during)
}

@Test func everyPairOfOrbitPathsLeavesRoomBetweenTheWorlds() {
    // Each allowed circle is inside the widest circle through its origin.
    // Even overlapping horizontal projections have vertical separation.
    let worlds = FlightPlanet.system
    func outer(_ p: FlightPlanet) -> (center: Vector3, radius: Float) {
        let r: Float = p.id == .eclipse ? 0 : FlightTuning.Property.orbitRadius.range.upperBound
        return (p.origin - Vector3(0, 0, r), r)
    }
    for i in worlds.indices {
        let a = worlds[i]
        for b in worlds.dropFirst(i + 1) {
            let x = outer(a), y = outer(b)
            let d = x.center - y.center
            let horizontal = max(0, Vector3(d.x, 0, d.z).length - x.radius - y.radius)
            let distance = (horizontal * horizontal + d.y * d.y).squareRoot()
            #expect(distance - a.radius - b.radius > 2, "\(a.id) and \(b.id)")
        }
    }
}

@Test func aRecordedInspectorEditChangesOnePlanetWithoutResettingFlight() throws {
    var launch = Flight()
    launch.step(.init(jump: true))
    for _ in 0..<118 { launch.step(.init()) }
    let tuning = FlightTuning(property: .gravity, value: 25, planet: .frost)
    var edited = launch
    edited.apply(tuning)
    #expect(edited.position == launch.position && edited.velocity == launch.velocity)
    #expect(edited.up == launch.up && edited.forward == launch.forward && edited.tick == launch.tick)
    #expect(edited.value(for: .gravity, planet: .frost) == 25)
    #expect(edited.planet(.meadow) == launch.planet(.meadow))
    #expect(edited.gravity(at: edited.position) != launch.gravity(at: launch.position))

    let samples = [FlightInput(tune: tuning),
                   FlightInput(tune: .init(property: .spin, value: -0.7, planet: .frost)),
                   FlightInput(tune: .init(property: .orbitPeriod, value: 41, planet: .frost))]
        + Array(repeating: FlightInput(), count: 70)
    let recording = try JSONEncoder().encode(samples)
    var original = launch, restored = launch
    for sample in samples { original.step(sample) }
    for sample in try JSONDecoder().decode([FlightInput].self, from: recording) { restored.step(sample) }
    for _ in samples { launch.step(.init()) }
    #expect(original == restored)
    #expect(original.value(for: .spin, planet: .frost) == -0.7)
    #expect(original.value(for: .orbitPeriod, planet: .frost) == 41)
    #expect((original.velocity - launch.velocity).length > 0.5)
}

@Test func aLaunchBoostAddsOnlyForwardMomentumAndCanBeBuffered() {
    var normal = Flight(), boosted = Flight()
    let forward = normal.forward
    normal.step(.init(jump: true))
    boosted.step(.init(jump: true, boost: 2.75))
    #expect((boosted.velocity - normal.velocity - forward * 2.75).length < 0.0001)
    var coast = boosted
    coast.step(.init())
    boosted.step(.init(jump: true, boost: 8))
    #expect(coast.velocity == boosted.velocity)

    for _ in 0..<257 { normal.step(.init()) }
    #expect(normal.ground == nil)
    boosted = normal
    normal.step(.init(jump: true))
    boosted.step(.init(jump: true, boost: 1.7))
    for _ in 0..<12 where normal.ground == nil {
        normal.step(.init())
        boosted.step(.init())
    }
    #expect(normal.ground == .frost && boosted.ground == normal.ground)
    let heading = normal.forward
    normal.step(.init())
    boosted.step(.init())
    #expect(normal.ground == nil && boosted.ground == nil)
    #expect((boosted.velocity - normal.velocity - heading * 1.7).length < 0.0001)
}

@Test func movementTuningHasExplicitBoundsAndIgnoresNonFiniteEvents() throws {
    var flight = Flight()
    flight.step(.init(move: [.nan, .infinity], turn: -.infinity,
                      tune: .init(property: .walkSpeed, value: .nan), boost: .nan))
    var normal = Flight()
    normal.step(.init())
    #expect(flight == normal)
    _ = try JSONEncoder().encode(flight)
    for property in FlightTuning.Property.allCases {
        var bounded = flight
        bounded.apply(.init(property: property, value: 1_000))
        #expect(bounded.value(for: property) == property.range.upperBound)
        bounded.apply(.init(property: property, value: -1_000))
        #expect(bounded.value(for: property) == property.range.lowerBound)
    }
    flight.step(.init(tune: .init(property: .walkSpeed, value: 4)))
    for _ in 0..<45 { flight.step(.init(move: [0, 1])) }
    #expect(abs(flight.speed - 4) < 0.001)
    normal = flight
    normal.step(.init(jump: true))
    flight.step(.init(jump: true, tune: .init(property: .jumpSpeed, value: 7.2)))
    #expect((flight.velocity - normal.velocity - normal.normal * 2).length < 0.001)
    normal = flight
    flight.apply(.init(property: .steering, value: 0))
    for _ in 0..<45 {
        normal.step(.init())
        flight.step(.init(move: [1, 0]))
    }
    #expect(flight.position == normal.position && flight.velocity == normal.velocity)
}
