import Foundation
import ShakerWorld
import Testing

@Test func saveFirstOvershootEvenAfterRetryAndTestTheCut() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(jump: true))
    for _ in 1..<500 { world.advance(.init(move: [1, 0])) }
    #expect(world.state.ground == .tide && world.state.failures == 0)
    world.advance(.init(reset: true))
    #expect(world.state.ground == .meadow)
    let file = try FlightArchive(world.recording).data()
    let test = try LandingTest.replay(FlightArchive.read(file))
    let before = world.state
    let search = try LandingTest.Search(world.recording)
    #expect(try search.advance() == nil)
    let exported = try #require(try search.advance())
    #expect(exported.fixture == test.fixture)
    #expect(world.state == before)
    #expect(try FlightArchive(world.recording).data() == file)
    let cut = try FlightArchive.read(test.fixture)
    #expect(cut.duration == 377 && cut.controls.count == 2)
    #expect(test.launch == 0 && test.approach == 257)
    #expect(test.branch.hasPrefix("meadow-frost-"))
    #expect(test.outcome == "tide@377" && !test.arrived)
    let embedded = try JSONDecoder().decode(FlightArchive.self, from: test.fixture)
    #expect(try LandingTest.check(embedded).outcome == "tide@377")
    #expect(throws: LandingTest.Failure.outcome(expected: "arrival", actual: "tide@377")) {
        try LandingTest.check(embedded, requireArrival: true)
    }
    #expect(throws: LandingTest.Failure.noExpectation) {
        try LandingTest.check(FlightArchive(cut))
    }
    let check = try LandingTest.check(cut, launch: 0, branch: test.branch, expected: "tide@377")
    #expect(check.fixture == test.fixture)
    for expected in ["arrival", "tide@378", "frost@377"] {
        #expect(throws: LandingTest.Failure.outcome(expected: expected, actual: "tide@377")) {
            try LandingTest.check(cut, launch: 0, branch: test.branch, expected: expected)
        }
    }
    #expect(throws: LandingTest.Failure.wrongAttempt(1)) {
        try LandingTest.check(cut, launch: 1, branch: test.branch, expected: test.outcome)
    }

    // The same launch with a different input at 96 is a successful
    // branch. Its result can never satisfy a check for the original.
    try world.load(cut)
    world.seek(to: 96)
    for _ in 96..<cut.duration { world.advance(.init()) }
    let fixed = try LandingTest.replay(world.recording, at: 0)
    #expect(fixed.outcome.hasPrefix("frost@") && fixed.arrived)
    let substitution = try FlightArchive(world.recording, landing: embedded.landing)
    #expect(throws: LandingTest.Failure.differentBranch) {
        try LandingTest.check(substitution, requireArrival: true)
    }
    #expect(throws: LandingTest.Failure.differentBranch) {
        try LandingTest.check(world.recording, launch: 0, branch: test.branch, expected: "arrival")
    }
    let arrival = try LandingTest.check(world.recording, launch: 0, branch: fixed.branch, expected: "arrival")
    #expect(arrival.arrived)
}

@Test func exportEclipseFallAfterRespawnAndASuccessfulRetry() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for sample in FlightTour.inputs.prefix(3898) { world.advance(sample) }
    for tick in world.tick..<4030 {
        world.advance(.init(move: [1, 0], jump: tick == 3909))
    }
    let approach = world.state
    let right = FlightInput(move: [1, 0])
    for _ in world.tick..<4149 { world.advance(right) }
    let beforeImpact = world.state
    #expect(beforeImpact.guided && beforeImpact.failures == 0)
    #expect(beforeImpact.eclipseDistance < beforeImpact.planet(.eclipse).radius + 0.1)
    world.advance(right)
    let respawn = world.state
    let original = world.recording
    #expect(respawn.lastLoss == .eclipse && respawn.failures == 1)
    #expect(respawn.ground == .chime && respawn.canLaunch && respawn.recoveryHint != nil)

    // Retry immediately. The loss marker persists through a good landing.
    world.advance(.init(jump: true))
    for _ in 0..<900 where world.state.ground == nil { world.advance(.init()) }
    let home = world.state
    let full = world.recording
    #expect(home.ground == .meadow && home.lit.contains(.eclipse))
    #expect(home.lastLoss == .eclipse && home.failures == 1)
    let retry = try LandingTest.replay(full, at: respawn.tick)
    #expect(retry.arrived && retry.outcome == "meadow@\(home.tick)")
    #expect(throws: LandingTest.Failure.wrongAttempt(respawn.tick)) {
        try LandingTest.check(full, launch: respawn.tick, branch: retry.branch, expected: "arrival")
    }

    // Theater searches a private world in two-second batches. Its playable
    // export must stop at the first fall, with no input from the next life.
    let search = try LandingTest.Search(full)
    for _ in 0..<(respawn.tick / (2 * Flight.tickRate)) { #expect(try search.advance() == nil) }
    let test = try #require(try search.advance())
    #expect(world.state == home && world.recording == full)
    let file = try JSONDecoder().decode(FlightArchive.self, from: test.fixture)
    let cut = try file.recording()
    #expect(cut == original)
    #expect(test.launch == 3897)
    #expect(cut.controls.contains { $0.time > test.launch && $0.value.jump })
    #expect(test.branch.hasPrefix("chime-meadow-"))
    #expect(test.outcome == "eclipse@4150" && cut.duration == 4150)
    let check = try LandingTest.check(file)
    #expect(check.approach == approach.tick && check.fixture == test.fixture)
    #expect(throws: LandingTest.Failure.outcome(expected: "arrival", actual: "eclipse@4150")) {
        try LandingTest.check(file, requireArrival: true)
    }

    let replay = Expedition(clock: .init(.manual)) { SolarSystem() }
    try replay.load(cut)
    replay.seek(to: cut.duration)
    replay.seekToLastJump()
    #expect(replay.tick == test.launch && replay.state.ground == .chime)
    replay.seek(to: check.approach)
    #expect(replay.state == approach)
    replay.seek(to: cut.duration - 1)
    #expect(replay.state == beforeImpact)
    replay.seek(to: cut.duration)
    #expect(replay.state == respawn)

    // An otherwise harmless input in the first second of the route
    // preserves the tick and outcome but belongs to a different take.
    var controls = cut.controls
    controls[0].value.listen = false
    let edited = try Recording(initial: Flight(), duration: cut.duration, controls: controls)
    #expect(try LandingTest.replay(edited).outcome == test.outcome)
    #expect(throws: LandingTest.Failure.differentBranch) {
        try LandingTest.check(edited, launch: test.launch, branch: test.branch, expected: test.outcome)
    }
}

@Test func manualRetryAndUnfinishedFlightsAreNotLosses() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(jump: true))
    world.advance(.init(reset: true))
    world.advance(.init(jump: true))
    #expect(throws: LandingTest.Failure.noMiss) { try LandingTest.replay(world.recording) }
    #expect(throws: LandingTest.Failure.noMiss) { try LandingTest.replay(FlightArchive.demonstration()) }
}

@Test func anEarlierArrivalOnTheSameRouteCannotPassForAFix() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(jump: true))
    for _ in 1..<320 { world.advance(.init()) }
    #expect(world.state.ground == .frost)
    world.advance(.init(reset: true))
    world.advance(.init(jump: true))
    for _ in 1..<500 { world.advance(.init(move: [1, 0])) }
    let test = try LandingTest.replay(world.recording)
    let cut = try FlightArchive.read(test.fixture)
    #expect(test.launch == 321 && test.outcome.hasPrefix("tide@"))
    #expect(throws: LandingTest.Failure.differentBranch) {
        try LandingTest.check(cut, launch: 0, branch: test.branch, expected: "arrival")
    }
}

@Test func missedSpringAndSwingCountEvenWhenThePilotLandsOnTheRightPlanet() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(countermelody: true))
    for _ in 0..<26 { world.advance(.init(action: true)) }
    for _ in 0..<200 { world.advance(.init()) }
    #expect(world.state.countermelody?.burst.missed == true && world.state.failures == 0)
    let spring = try LandingTest.replay(world.recording)
    #expect(spring.launch == 27 && spring.outcome == "missedRing@128" && !spring.arrived)
    #expect(spring.branch.hasPrefix("meadow-meadow-"))
    #expect(throws: LandingTest.Failure.outcome(expected: "arrival", actual: "missedRing@128")) {
        try LandingTest.check(FlightArchive.read(spring.fixture), launch: 27, branch: spring.branch, expected: "arrival")
    }

    world.restore(Flight())
    for input in FlightTour.countermelody { world.advance(input) }
    #expect(throws: LandingTest.Failure.noMiss) { try LandingTest.replay(world.recording) }
    #expect(try LandingTest.replay(world.recording, at: 91).arrived)
    #expect(try LandingTest.replay(world.recording, at: 3444).arrived)

    world.seek(to: 3445)
    #expect(world.state.countermelody?.swing.swinging == true)
    world.advance(.init())
    #expect(world.state.countermelody?.retries == 1 && world.state.ground == nil)
    for _ in 0..<200 { world.advance(.init()) }
    let swing = try LandingTest.replay(world.recording)
    #expect(swing.launch == 3444 && swing.outcome == "missedSwing@3597" && !swing.arrived)
    #expect(swing.branch.hasPrefix("ember-ember-"))
}

@Test func aLocalJumpTargetsTheDeparturePlanetEvenWithAnUnlitBeacon() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for _ in 0..<200 { world.advance(.init(move: [0, -1])) }
    #expect(world.state.goal == .frost && !world.state.canLaunch)
    world.advance(.init(jump: true, boost: -20))
    for _ in 0..<1100 { world.advance(.init(move: [-1, 0])) }
    let drift = try LandingTest.replay(world.recording)
    #expect(drift.branch.hasPrefix("meadow-meadow-") && drift.outcome == "drift@1162")
    world.seek(to: 200)
    world.advance(.init(jump: true))
    for _ in 0..<360 { world.advance(.init()) }
    #expect(try LandingTest.replay(world.recording, at: 200).arrived)
}

@Test func landingCaptureRequiresAnOrdinaryWorldAndValidInputs() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    var custom = Flight()
    custom.goal = .ember
    world.restore(custom)
    world.advance(.init(jump: true))
    for _ in 1..<500 { world.advance(.init(move: [1, 0])) }
    #expect(throws: RecordingError.incompatible) { try LandingTest.replay(world.recording) }

    world.restore(Flight())
    world.advance(.init(jump: true))
    for _ in 1..<500 { world.advance(.init(move: [1.01, 0])) }
    #expect(throws: RecordingError.incompatible) { try LandingTest.replay(world.recording) }
}
