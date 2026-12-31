import Foundation
import ShakerGeometry
import Testing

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
