import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

@Test func firstDawnCanStartEitherAnOrdinaryEncoreOrAnExpertSpring() throws {
    var flight = Flight()
    #expect(flight.countermelody == nil && flight.trialRings.isEmpty)
    for input in FlightTour.inputs { flight.step(input) }
    #expect(flight.won)
    var encore = flight
    encore.step(.init(encore: true))
    #expect(encore.countermelody == nil && encore.objective == .launch)
    flight.step(.init(countermelody: true))
    #expect(!flight.won && flight.dawnTicks == 0 && flight.objective == .trial)
    #expect(flight.trialWorld == .meadow && flight.trialRings.count == 2)
    #expect(flight.trialTool == .repel && !flight.canLaunch)
    for _ in 0..<90 { flight.step(.init(action: true)) }
    #expect(flight.trialReady && flight.ground == .meadow)
    let snapshot = try JSONEncoder().encode(flight)
    var restored = try JSONDecoder().decode(Flight.self, from: snapshot)
    for tick in 0..<350 where flight.trialWorld != nil {
        let sample = FlightInput(move: tick > 0 && tick <= 85 ? [0, 1] : .zero)
        flight.step(sample)
        restored.step(sample)
    }
    #expect(restored == flight && flight.canLaunch)
    #expect(flight.countermelody?.cleared == [.meadow])
}

@Test func releaseRepelAndSteerOntoTheMovingRing() {
    var flight = Flight()
    flight.step(.init(countermelody: true))
    for _ in 0..<90 { flight.step(.init(action: true)) }
    #expect(flight.trialReady && flight.trialProgress > 0.6 && flight.toolAcceleration == .zero)
    flight.step(.init())
    #expect(flight.ground == nil && flight.toolAcceleration.length > 30)
    var crossed = false
    for tick in 0..<360 where flight.ground == nil {
        flight.step(.init(move: tick < 60 ? [-1, 0] : .zero))
        if flight.trialRings.last?.active == true { crossed = true }
    }
    #expect(crossed && flight.canLaunch && flight.goal == .frost)
    #expect(flight.countermelody?.cleared == [.meadow] && flight.trialRings.isEmpty)
    flight.step(.init(reset: true))
    #expect(flight.canLaunch && flight.countermelody?.cleared == [.meadow])
}

@Test func theExpertSpringCannotBeSkippedAndRestartsLocally() {
    var flight = Flight()
    flight.step(.init(countermelody: true))
    flight.step(.init(jump: true))
    #expect(!flight.guided)
    for _ in 0..<340 where flight.ground == nil { flight.step(.init()) }
    #expect(flight.trialWorld == .meadow && !flight.canLaunch)
    flight.step(.init(reset: true))
    for _ in 0..<26 { flight.step(.init(action: true)) }
    #expect(!flight.trialReady)
    flight.step(.init())
    for _ in 0..<350 where flight.ground == nil { flight.step(.init()) }
    #expect(flight.countermelody?.burst.missed == true && !flight.canLaunch)
    let retries = flight.countermelody?.retries
    flight.step(.init(reset: true))
    #expect(flight.trialWorld == .meadow && flight.atSpring && flight.energy == 1)
    #expect(flight.countermelody?.retries == retries)
}

@Test func theExpertButtonIsAnOptionalRecordingEvent() throws {
    let input = FlightInput(jump: true)
    let data = try JSONEncoder().encode(input)
    #expect(!String(decoding: data, as: UTF8.self).contains("countermelody"))
    #expect(try JSONDecoder().decode(FlightInput.self, from: data) == input)
    let world = World(clock: .init(.manual)) { SolarSystem() }
    world.advance(FlightInput(countermelody: true))
    for _ in 0..<90 { world.advance(FlightInput(action: true)) }
    let state = world.state
    world.seek(to: 0)
    #expect(world.state.countermelody == nil)
    world.seek(to: 91)
    #expect(world.state == state && world.state.trialReady)
}

private func steer(_ flight: Flight, toward target: Vector3? = nil) -> SIMD2<Float> {
    let direction = (target ?? flight.objectiveTarget) - flight.position
    let x = dot(direction, flight.right), y = dot(direction, flight.forward)
    let length = max(0.01, (x * x + y * y).squareRoot())
    return [x / length, y / length]
}

private func crossFromBeacon(_ flight: inout Flight) {
    for _ in 0..<235 { flight.step(.init()) }
    for _ in 0..<250 where flight.objective == .returnToPad {
        flight.step(.init(move: steer(flight)))
    }
    flight.step(.init(jump: true))
    for _ in 0..<1100 where flight.ground == nil { flight.step(.init()) }
    for _ in 0..<510 where flight.objective == .beacon {
        flight.step(.init(move: steer(flight)))
    }
}

private func reachFrostRelay() -> Flight {
    var flight = Flight()
    flight.step(.init(countermelody: true))
    for _ in 0..<90 { flight.step(.init(action: true)) }
    flight.step(.init())
    for tick in 0..<400 where flight.ground == nil {
        flight.step(.init(move: tick < 60 ? [-1, 0] : .zero))
    }
    crossFromBeacon(&flight)
    return flight
}

private func skateToPlate(_ flight: inout Flight) {
    for _ in 0..<310 where flight.countermelody?.ice.touching(flight) == false {
        flight.step(.init(move: steer(flight)))
    }
}

private func ringPlate(_ flight: inout Flight) {
    skateToPlate(&flight)
    for _ in 0..<160 where !flight.trialReady { flight.step(.init(action: true)) }
    flight.step(.init())
}

@Test func turningOnFrostKeepsTheEarnedGlovePointingAtTheNextPlate() throws {
    var flight = reachFrostRelay()
    let rings = flight.trialRings
    try #require(rings.count == 3 && rings[0].active)
    let normal = rings[0].normal
    let offset = rings[1].center - rings[0].center
    let toward = (offset - normal * dot(offset, normal)).normalized()
    var plain = OrbitMesh(), earned = OrbitMesh(), turned = OrbitMesh()
    plain.trials(flight, time: flight.time)
    flight.secrets.insert(.frost)
    let echo = try #require(flight.trialEcho)
    #expect(echo.up == normal && dot(echo.forward, toward) > 0.999)
    earned.trials(flight, time: flight.time)
    // Hold the planet and the pulse still while the pilot looks right.
    flight.forward = flight.right
    turned.trials(flight, time: flight.time)
    #expect(earned.data == turned.data)
    #expect(earned.count - plain.count <= 534) // Original glove and halo budget.
    let reach = stride(from: plain.data.count, to: earned.data.count, by: 3).map { i in
        let p = earned.data[i]
        return dot(Vector3(p.x, p.y, p.z) - echo.position, toward)
    }
    #expect((reach.max() ?? 0) > 0.23)
}

@Test func anchorTheMovingIceAndReleaseOnThePulse() {
    var flight = reachFrostRelay()
    #expect(flight.trialWorld == .frost && !flight.canLaunch && !flight.lit.contains(.frost))
    #expect(flight.trialTool == .anchor && flight.trialRings.count == 3)
    skateToPlate(&flight)
    for _ in 0..<30 { flight.step(.init(action: true)) }
    flight.step(.init())
    #expect(flight.countermelody?.ice.completed == 0)
    let body = flight.planet(.frost)
    let local = body.rotation.inverse.rotate(flight.position - body.center)
    var sliding = flight
    for _ in 0..<165 {
        flight.step(.init(action: true))
        sliding.step(.init())
    }
    let current = flight.planet(.frost)
    #expect((current.rotation.inverse.rotate(flight.position - current.center) - local).length < 0.001)
    #expect((sliding.position - flight.position).length > 0.2)
    #expect(!flight.trialReady && flight.countermelody?.ice.completed == 0)
    for _ in 0..<180 where !flight.trialReady { flight.step(.init(action: true)) }
    flight.step(.init())
    #expect(flight.countermelody?.ice.completed == 1 && flight.trialRings[0].complete)
    flight.step(.init(reset: true))
    #expect(flight.countermelody?.ice.completed == 1 && flight.trialRings[1].active)
    ringPlate(&flight)
    ringPlate(&flight)
    #expect(flight.countermelody?.cleared == [.meadow, .frost] && flight.lit.contains(.frost))
    #expect(flight.canLaunch && flight.goal == .tide)
}

private func reachTideCrossing() -> Flight {
    var flight = reachFrostRelay()
    for _ in 0..<3 { ringPlate(&flight) }
    crossFromBeacon(&flight)
    return flight
}

private func pullPearl(_ flight: inout Flight) {
    let completed = flight.countermelody?.current.completed
    for _ in 0..<510 where !flight.trialReady {
        flight.step(.init(move: steer(flight)))
    }
    for _ in 0..<20 { flight.step(.init()) }
    for _ in 0..<215 where flight.countermelody?.current.completed == completed {
        flight.step(.init(action: true))
    }
}

@Test func eachPearlNeedsItsOwnCrossingAndResetKeepsTheFirstOne() {
    var flight = reachTideCrossing()
    #expect(flight.trialWorld == .tide && flight.trialTool == .attract)
    #expect(flight.tidePearl != nil && !flight.lit.contains(.tide))
    pullPearl(&flight)
    #expect(flight.countermelody?.current.completed == 1 && flight.actionLock)
    for _ in 0..<150 { flight.step(.init(action: true)) }
    #expect(flight.toolTarget == nil && !flight.canLaunch)
    flight.step(.init(reset: true))
    #expect(flight.countermelody?.current.completed == 1 && flight.trialRings.count == 3)
    pullPearl(&flight)
    #expect(flight.countermelody?.cleared == [.meadow, .frost, .tide])
    #expect(flight.tidePearl == nil && flight.pearlCharge == 1)
    #expect(flight.goal == .ember && flight.canLaunch)
}

@Test func pullingFromTheWrongSideSpendsEnergyWithoutScoring() throws {
    var flight = reachTideCrossing()
    flight.step(.init(reset: true))
    let original = try #require(flight.tidePearl)
    for _ in 0..<92 { flight.step(.init(action: true)) }
    let moved = try #require(flight.tidePearl)
    #expect((moved - original).length > 1 && flight.energy < 0.7)
    #expect(flight.toolTarget != nil && flight.toolAcceleration == .zero)
    for _ in 0..<210 { flight.step(.init(action: true)) }
    #expect(flight.energy == 0 && !flight.trialReady && flight.countermelody?.current.completed == 0)
    for _ in 0..<145 { flight.step(.init()) }
    #expect(flight.energy == 1)
    pullPearl(&flight)
    #expect(flight.countermelody?.current.completed == 1)
}

private func reachEmberLip(holdingFlip: Bool = false) -> Flight {
    var flight = reachTideCrossing()
    for _ in 0..<2 {
        pullPearl(&flight)
        for _ in 0..<20 { flight.step(.init()) }
    }
    crossFromBeacon(&flight)
    for _ in 0..<120 { flight.step(.init()) }
    for _ in 0..<500 where flight.latchPoint == nil {
        flight.step(.init(move: steer(flight)))
    }
    flight.step(.init(action: true))
    for _ in 0..<175 { flight.step(.init(action: holdingFlip)) }
    for _ in 0..<280 where (flight.strip?.angle ?? 0) < 1.18 {
        flight.step(.init(move: steer(flight), action: holdingFlip))
    }
    return flight
}

private func carryEmberSpark(_ flight: inout Flight) {
    flight.step(.init())
    for _ in 0..<145 { flight.step(.init()) }
    for _ in 0..<260 where !flight.emberBell {
        flight.step(.init(move: steer(flight)))
    }
    flight.step(.init(jump: true))
    for _ in 0..<250 where flight.ground == nil { flight.step(.init()) }
    for _ in 0..<400 where flight.trialWorld == .ember {
        flight.step(.init(move: steer(flight)))
    }
}

@Test func holdingFlipToTheLipPromptsAReleaseBeforeTheSwing() {
    var flight = reachEmberLip(holdingFlip: true)
    flight.step(.init(action: true))
    #expect(flight.onStrip && flight.countermelody?.swing.reachedLip == true)
    #expect(flight.trialHint == "Release Tether before the swing")
    flight.step(.init())
    #expect(flight.trialHint == "Hold Tether to swing across")
    flight.step(.init(action: true))
    #expect(flight.countermelody?.swing.swinging == true)
}

@Test func swingAcrossTheGapAndReleaseInsideTheFarField() throws {
    var flight = reachEmberLip()
    #expect(flight.trialWorld == .ember && flight.onStrip && !flight.emberBell)
    #expect(flight.trialTool == .tether && flight.countermelody?.swing.crossed == false)
    for _ in 0..<180 where !flight.trialReady { flight.step(.init(action: true)) }
    #expect(flight.trialReady && flight.timeScale < 0.8 && flight.energy < 1)
    #expect(flight.ground == nil && flight.tetherLength != nil && flight.toolTarget != nil)
    let atGate = try JSONEncoder().encode(flight)
    var late = try JSONDecoder().decode(Flight.self, from: atGate)
    var window = 0
    var high: Float = 0
    for _ in 0..<200 where late.inverted {
        if late.trialReady { window += 1 }
        high = max(high, late.strip?.radius ?? 0)
        late.step(.init(action: true))
    }
    #expect(window >= 38 && high <= 10)
    #expect(!late.inverted && late.countermelody?.swing.missed == true && !late.emberBell)
    carryEmberSpark(&flight)
    #expect(flight.emberBell && flight.canLaunch && flight.lit.contains(.ember))
    #expect(flight.goal == .chime && flight.countermelody?.cleared.count == 4)
}

@Test func walkingCannotCrossTheDarkStripAndResetRestoresTheLip() {
    var flight = reachEmberLip()
    for _ in 0..<240 { flight.step(.init(move: [0, 1])) }
    #expect(flight.onStrip && !flight.emberBell)
    #expect((flight.strip?.angle ?? 2) <= TetherTrial.edge)
    flight.step(.init(action: true))
    flight.step(.init())
    #expect(flight.countermelody?.swing.missed == true && !flight.inverted)
    let retries = flight.countermelody?.retries
    flight.step(.init(reset: true))
    #expect(flight.onStrip && flight.trialWorld == .ember && flight.countermelody?.retries == retries)
    for _ in 0..<180 where !flight.trialReady { flight.step(.init(action: true)) }
    flight.step(.init())
    #expect(flight.countermelody?.swing.crossed == true && flight.inverted)
    flight.step(.init(reset: true))
    #expect(flight.onStrip && flight.countermelody?.swing.crossed == true)
    carryEmberSpark(&flight)
    #expect(flight.emberBell && flight.canLaunch)
}

private func reachChimeWave() -> Flight {
    var flight = reachEmberLip()
    for _ in 0..<180 where !flight.trialReady { flight.step(.init(action: true)) }
    carryEmberSpark(&flight)
    crossFromBeacon(&flight)
    return flight
}

private func meetWave(_ flight: inout Flight, holding: Bool = false) {
    for _ in 0..<1100 where !flight.trialReady {
        let center = flight.objectiveTarget
        let move = (center - flight.position).length > 0.28 ? steer(flight) : .zero
        flight.step(.init(move: move, action: holding))
    }
}

private func catchCrest(_ flight: inout Flight) {
    meetWave(&flight)
    flight.step(.init(action: true))
    flight.step(.init())
}

@Test func catchOppositeCrestsThenJumpOnTheMiddlePulse() {
    var flight = reachChimeWave()
    #expect(flight.trialWorld == .chime && !flight.canLaunch && !flight.lit.contains(.chime))
    catchCrest(&flight)
    #expect(flight.countermelody?.pulse.completed == 1 && flight.trialRings[1].active)
    catchCrest(&flight)
    #expect(flight.countermelody?.pulse.completed == 2 && flight.trialRings[2].active)
    meetWave(&flight)
    #expect(flight.trialReady && !flight.chimeSynced)
    flight.step(.init(jump: true))
    #expect(flight.chimeSynced && flight.lit.contains(.chime))
    #expect(flight.guided && flight.goal == .eclipse && flight.countermelody?.cleared.count == 5)
}

@Test func holdingTetherCannotCatchTheNextCrestAndResetKeepsTheFirst() {
    var flight = reachChimeWave()
    meetWave(&flight)
    flight.step(.init(action: true))
    meetWave(&flight, holding: true)
    #expect(flight.trialReady && flight.countermelody?.pulse.completed == 1)
    flight.step(.init(reset: true))
    #expect(flight.countermelody?.pulse.completed == 1 && flight.trialWorld == .chime)
    catchCrest(&flight)
    #expect(flight.countermelody?.pulse.completed == 2)
    flight.step(.init(jump: true))
    #expect(!flight.guided && !flight.chimeSynced)
    flight.step(.init(reset: true))
    #expect(flight.trialRings[2].active && !flight.canLaunch)
    meetWave(&flight)
    flight.step(.init(jump: true))
    #expect(flight.chimeSynced && flight.guided)
}

private func reachEclipseBend() -> Flight {
    var flight = reachChimeWave()
    catchCrest(&flight)
    catchCrest(&flight)
    meetWave(&flight)
    flight.step(.init(jump: true))
    return flight
}

private func flyOuterRing(_ flight: inout Flight, repelling: Bool, latency: Int) {
    var reaction = 0
    for _ in 0..<945 where flight.ground == nil {
        if flight.trialReady { reaction += 1 }
        let correct = flight.trialReady && reaction > latency
        flight.step(.init(move: correct && !repelling ? [-1, 0] : .zero, action: correct && repelling))
    }
}

@Test func steerOrRepelOutwardAndCarryAllSixVoicesHome() throws {
    var launch = reachEclipseBend()
    #expect(launch.trialWorld == .eclipse && launch.trialTool == .repel)
    #expect(launch.trialRings.count == 2 && !launch.lit.contains(.eclipse))
    for _ in 0..<450 where !launch.trialReady { launch.step(.init()) }
    #expect(launch.trialReady && launch.trialRings[0].complete && launch.trialRings[1].active)
    let snapshot = try JSONEncoder().encode(launch)
    for repelling in [true, false] {
        var flight = try JSONDecoder().decode(Flight.self, from: snapshot)
        flyOuterRing(&flight, repelling: repelling, latency: 30)
        #expect(flight.ground == .meadow && flight.objective == .home && flight.failures == 0)
        #expect(flight.countermelody?.cleared == Set(PlanetID.allCases))
        #expect(flight.countermelody?.bend?.far.complete == true)
        for _ in 0..<450 where !flight.won { flight.step(.init(move: steer(flight))) }
        #expect(flight.won && flight.lit == Set(PlanetID.allCases))
        #expect(flight.trialRings.isEmpty && flight.countermelody?.retries == 0)
    }
}

@Test func theOuterRingRequiresACorrectionAndRetryStartsAtChime() {
    let launch = reachEclipseBend()
    for held in [true, false] {
        var flight = launch
        for _ in 0..<960 where flight.ground == nil { flight.step(.init(action: held)) }
        #expect(flight.ground == .chime && flight.canLaunch && flight.lastLoss == .missedGate)
        #expect(flight.countermelody?.bend == nil && flight.countermelody?.retries == 1)
        #expect(flight.chimeSynced && !flight.lit.contains(.eclipse))
        for _ in 0..<217 { flight.step(.init()) }
        flight.step(.init(jump: true))
        #expect(flight.trialWorld == .eclipse && flight.trialRings != launch.trialRings)
        flyOuterRing(&flight, repelling: true, latency: 24)
        #expect(flight.ground == .meadow && flight.lit.contains(.eclipse))
        flight.step(.init(reset: true))
        #expect(flight.ground == .chime && !flight.lit.contains(.eclipse))
        #expect(flight.countermelody?.cleared.count == 5 && flight.canLaunch)
    }
}

@Test func replayCountermelodyFromFreshInputsAndRestoreAnInvertedSwing() throws {
    let world = World(clock: .init(.manual)) { SolarSystem() }
    let controls = FlightTour.countermelody
    var seen: [PlanetID] = []
    for input in controls {
        world.advance(input)
        if let id = world.state.trialWorld, id != seen.last { seen.append(id) }
    }
    let end = world.state
    #expect(seen == PlanetID.allCases)
    #expect(end.won && end.dawn == 1 && end.failures == 0 && end.countermelody?.retries == 0)
    #expect(end.countermelody?.cleared == Set(PlanetID.allCases))
    world.seek(to: 3488)
    let swing = world.state
    #expect(swing.countermelody?.swing.swinging == true && swing.inverted && !swing.onStrip)
    let snapshot = try JSONEncoder().encode(swing)
    var restored = try JSONDecoder().decode(Flight.self, from: snapshot)
    for input in controls.dropFirst(swing.tick) { restored.step(input) }
    #expect(restored == end)
    world.seek(to: 0)
    #expect(world.state == Flight())
    world.seek(to: end.tick)
    #expect(world.state == end)
}

@Test func overtonesShowTheGloveOnEachWorldWithoutChangingFlight() throws {
    var ordinary = Flight()
    var rewarded = Flight()
    let notes = Set(PlanetID.allCases.filter { $0 != .eclipse })
    rewarded.secrets = notes
    #expect(rewarded.trialEcho == nil)
    var shown: Set<PlanetID> = []
    for input in FlightTour.countermelody {
        ordinary.step(input)
        rewarded.step(input)
        guard let id = ordinary.trialWorld, !shown.contains(id) else { continue }
        #expect(ordinary.trialEcho == nil)
        var partial = ordinary
        partial.secrets.insert(.meadow)
        if id != .meadow { #expect(partial.trialEcho == nil) }
        let echo = try #require(rewarded.trialEcho)
        #expect(echo.position.finite && (echo.position - rewarded.objectiveTarget).length < 4)
        if id != .eclipse {
            partial.secrets = [id]
            #expect(partial.trialEcho == echo)
        }
        shown.insert(id)
    }
    #expect(shown == Set(PlanetID.allCases) && rewarded.trialEcho == nil)
    rewarded.secrets = []
    #expect(rewarded == ordinary)
}

@Test func steeringIntoTheSpringTargetCanBrakeAgainstChangingFields() {
    var dawn = Flight()
    for input in FlightTour.inputs { dawn.step(input) }
    for _ in 0..<8 {
        for _ in 0..<968 { dawn.step(.init()) }
        for delay in [0, 14, 27] {
            var flight = dawn
            flight.step(.init(countermelody: true))
            for _ in 0..<145 where !flight.trialReady { flight.step(.init(action: true)) }
            for _ in 0..<delay { flight.step(.init(action: true)) }
            #expect(flight.trialReady)
            flight.step(.init())
            for _ in 0..<360 where flight.ground == nil {
                flight.step(.init(move: steer(flight)))
            }
            #expect(flight.canLaunch && flight.countermelody?.cleared == [.meadow])
        }
    }
}
