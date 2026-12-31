import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

private func firstFrostLanding() -> Flight {
    var flight = Flight()
    flight.step(.init(jump: true))
    for _ in 0..<360 where flight.ground == nil { flight.step(.init()) }
    return flight
}

@MainActor @Test func firstWalkNamesTheControlThatThePlayerUsed() {
    let flight = firstFrostLanding()
    let controls = OrbitControls()
    func prompt() -> String {
        flight.controlPrompt(keyboard: false, trial: nil, walk: controls.walkControl).text
    }
    let touch = "Drag Move toward the bell"
    let keys = "Use WASD to reach the bell"
    #expect(prompt() == touch)
    #expect(flight.controlPrompt(keyboard: true, trial: nil).text == keys)
    #expect(flight.controlPrompt(keyboard: false, trial: nil, walk: .watching).text == "Walk to the bell")
    controls.key("Space", down: true)
    controls.key("Space", down: false)
    #expect(prompt() == keys)
    // A touch jump after branching a keyboard flight in Theater.
    controls.releaseAll()
    controls.setJump(true)
    controls.setJump(false)
    controls.gamepad(left: [0.01, 0], right: .zero, buttons: 0)
    #expect(prompt() == touch)
    controls.gamepad(left: .zero, right: .zero, buttons: 1)
    #expect(prompt() == "Left stick toward the bell")
    controls.gamepad(left: [0, -1], right: .zero, buttons: 0)
    controls.setMove([0, 1])
    controls.gamepad(left: [0, -1], right: .zero, buttons: 0)
    #expect(prompt() == touch)
}

@Test func frostStickGlintTracksThePaperGuideUntilTheBellWakes() throws {
    var flight = firstFrostLanding()
    let arrow = try #require(WalkingGuide.bearing(flight))
    #expect(WalkingGuide.firstWalkBearing(flight, keeping: nil) == arrow)
    let shifted = arrow * cos(Float(0.05)) + SIMD2(-arrow.y, arrow.x) * sin(Float(0.05))
    #expect(WalkingGuide.firstWalkBearing(flight, keeping: shifted) == shifted)
    #expect(WalkingGuide.firstWalkBearing(flight, keeping: -arrow) == arrow)
    var encore = flight
    encore.encores = 1
    #expect(WalkingGuide.firstWalkBearing(encore, keeping: arrow) == nil)
    for _ in 0..<95 { flight.step(.init(move: [0, 1])) }
    #expect(flight.checkpoint == .frost)
    #expect(WalkingGuide.firstWalkBearing(flight, keeping: arrow) == nil)
    #expect(flight.controlPrompt(keyboard: false, trial: nil).text == "Jump to Tide")
    #expect(arrival(.tide, delay: 0).controlPrompt(keyboard: false, trial: nil).text == "Walk to the beacon")
}

// Face the target, then wait on the rotating ground. Tide starts on the
// usual landing latitude. At Ember's pole the arch rotates in plain view.
private func arrival(_ planet: PlanetID, delay: Int) -> Flight {
    var f = Flight()
    f.checkpoint = planet == .ember ? .tide : .frost
    f.ground = planet
    f.goal = planet
    f.landingAge = 0
    f.normal = planet == .ember ? [0, 1, 0] : [0, 0.6, 0.8]
    f.up = f.normal
    f.forward = planet == .ember ? [0, 0, 1] : [0, 0.8, -0.6]
    let body = f.planet(planet)
    f.position = body.center + f.normal * body.radius
    f.velocity = body.surfaceVelocity(at: f.position)
    for _ in 0..<delay { f.step(.init()) }
    return f
}

@MainActor @Test func aForwardTouchAfterWaitingReachesThePearlAndArch() throws {
    for planet in [PlanetID.tide, .ember] {
        let start = arrival(planet, delay: (planet == .tide ? 6 : 5) * Flight.tickRate)
        let arrow = try #require(WalkingGuide.bearing(start))
        #expect(abs(arrow.x) > 0.25)
        var raw = start, assisted = start
        let controls = OrbitControls()
        controls.setMove([0, 1])
        let first = controls.sample(for: start)
        #expect(first.move.x * arrow.x > 0 && abs(first.move.x) <= 0.24)
        #expect(abs(first.move.x * first.move.x + first.move.y * first.move.y - 1) < 0.00001)
        for _ in 0..<200 where raw.objective == start.objective { raw.step(.init(move: [0, 1])) }
        for _ in 0..<200 where assisted.objective == start.objective {
            let input = controls.sample(for: assisted)
            #expect(input == first)
            assisted.step(input)
        }
        #expect(raw.objective == start.objective)
        #expect(assisted.objective == (planet == .tide ? .pearl : .latch))
        #expect(!assisted.canLaunch && assisted.pearlCharge == 0 && !assisted.inverted)
    }
}

@MainActor @Test func aSmallSteerCancelsTheCorrectionForTheRestOfTheApproach() {
    let f = arrival(.tide, delay: 720)
    let c = OrbitControls()
    c.setMove([0, 1])
    #expect(c.sample(for: f).move.x != 0)
    c.setMove([0.2, 0.8])
    #expect(c.sample(for: f) == c.sample())
    c.setMove([0, 1])
    #expect(c.sample(for: f).move == [0, 1])
    let tap = OrbitControls()
    tap.setMove([0, 1])
    #expect(tap.sample(for: f).move.x != 0)
    tap.setMove(.zero)
    tap.setMove([0, 1])
    #expect(tap.sample(for: f).move == [0, 1])
    let look = OrbitControls()
    look.setMove([0, 1])
    look.look(by: [2, 0])
    #expect(look.sample(for: f).move == [0, 1])
    #expect(look.sample(for: f).move == [0, 1])
}

@MainActor @Test func onlyTheVirtualStickGetsTheArrivalCorrection() {
    let f = arrival(.ember, delay: 600)
    let key = OrbitControls()
    key.key("KeyW", down: true)
    #expect(key.sample(for: f).move == [0, 1])
    let pad = OrbitControls()
    pad.gamepad(left: [0, -1], right: .zero, buttons: 0)
    #expect(pad.sample(for: f).move == [0, 1])
    let touch = OrbitControls()
    touch.setMove([0, 1])
    touch.setJump(true)
    #expect(touch.sample(for: f) == FlightInput(move: [0, 1], jump: true))
}

@MainActor @Test func touchCorrectionFadesAtBothConeEdgesAndSkipsOtherRoutes() {
    var f = arrival(.ember, delay: 0)
    f.landingAge = 5
    func correction(_ alignment: Float, x: Float = 0) -> Float {
        f.forward = [(1 - alignment * alignment).squareRoot(), 0, alignment]
        let c = OrbitControls()
        c.setMove([x, 1])
        let plain = c.sample().move
        return abs(c.sample(for: f).move.x - plain.x)
    }
    #expect(correction(0.83) == 0)
    #expect(correction(0.841) < 0.001)
    #expect((0.10...0.14).contains(correction(0.88)))
    #expect(correction(0.93) > 0.20)
    #expect(correction(0.93, x: 0.099) < 0.001)
    #expect(correction(0.93, x: 0.101) == 0)
    f.landingAge = 1
    #expect(correction(0.93) == 0)
    f.landingAge = 5
    f.trail = OvertoneTrail(planet: .ember, index: 1)
    #expect(correction(0.93) == 0)
    f.trail = nil
    f.countermelody = Countermelody()
    #expect(correction(0.93) == 0)
    f.countermelody = nil
    f.encores = 1
    #expect(correction(0.93) == 0)
}

@MainActor @Test func aDelayedTouchIsRecordedOnceAndReplaysWithoutTouchControls() throws {
    let world = World(clock: .init(.manual)) { SolarSystem() }
    let controls = OrbitControls()
    controls.releaseAll()
    for input in FlightTour.inputs {
        if world.state.ground == .tide { break }
        _ = controls.sample(for: world.state)
        world.advance(input)
    }
    try #require(world.state.ground == .tide)
    for _ in 0..<(5 * Flight.tickRate) { world.advance(controls.sample(for: world.state)) }
    let before = world.recording.controls.count
    controls.setMove([0, 1])
    for _ in 0..<40 { world.advance(controls.sample(for: world.state)) }
    #expect(world.recording.controls.count == before + 1)
    let sample = try #require(world.recording.input(at: world.tick - 1))
    #expect(sample.move.x != 0 && sample.turn == 0)
    let replay = World(clock: .init(.manual)) { SolarSystem() }
    try replay.load(FlightArchive.read(FlightArchive(world.recording).data()))
    replay.seek(to: world.tick)
    #expect(replay.state == world.state)
}
