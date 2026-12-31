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

private func pilotInView(_ flight: Flight, pitch: Float, aspect: Float, within range: ClosedRange<Float>) -> Bool {
    let shot = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: pitch, time: flight.time)
    let chest = flight.position + flight.up * 0.87 - shot.eye
    let span = 2 * dot(chest, shot.forward) * tan(shot.verticalFOV * 0.5)
    return span > 0 && range.contains(0.5 - dot(chest, shot.vertical) / span)
}

@MainActor @Test func walkingOrJumpingAfterLookingUpOrDownBringsThePilotBackIntoView() {
    for swipe: Float in [-190, 190] {
        for jump in [false, true] {
            var flight = firstFrostLanding()
            let controls = OrbitControls()
            controls.look(by: [0, swipe], dragging: true)
            for _ in 0..<120 { flight.step(controls.sample(for: flight)) }
            controls.endLook()
            let idle = controls.pitch
            #expect(abs(idle) == 0.75)

            let move: SIMD2<Float> = jump ? .zero : [0, 1]
            controls.setMove(move)
            if jump { controls.setJump(true); controls.setJump(false) }
            var reference = flight
            for tick in 0..<60 {
                flight.step(controls.sample(for: flight))
                reference.step(.init(move: move, jump: jump && tick == 0))
                if tick == 0 { #expect(abs(controls.pitch - idle) < 0.05) }
            }
            #expect(flight == reference)
            for aspect: Float in [390 / 772, 844 / 390] {
                #expect(pilotInView(flight, pitch: controls.pitch, aspect: aspect, within: 0.2...0.8))
            }
        }
    }
}

@MainActor @Test func releasingAnExtremeFirstLookRestoresThePilotWhileStandingStill() throws {
    for swipe: Float in [-190, 190] {
        var flight = firstFrostLanding()
        try #require(flight.firstWalk)
        let controls = OrbitControls(), reference = OrbitControls()
        controls.look(by: [54, swipe], dragging: true)
        reference.look(by: [54, 0], dragging: true)
        func step(_ ticks: Int) {
            for _ in 0..<ticks {
                let input = controls.sample(for: flight)
                #expect(input == reference.sample(for: flight))
                flight.step(input)
            }
        }
        step(180)
        let held = controls.pitch
        #expect(abs(held) == 0.75)
        #expect(!pilotInView(flight, pitch: held, aspect: 390 / 772, within: 0.2...0.8))
        controls.release(.look)
        reference.release(.look)
        step(72)
        #expect(controls.pitch == held)
        step(48)
        #expect((0.3...0.5).contains(abs(controls.pitch)))
        step(60)
        #expect(controls.pitch == 0)
        for aspect: Float in [320 / 568, 390 / 772, 844 / 390] {
            #expect(pilotInView(flight, pitch: controls.pitch, aspect: aspect, within: 0.35...0.65))
        }
    }
}

@MainActor @Test func automaticFrostRecoveryKeepsTheEclipseSweepAvailable() throws {
    var launch = Flight()
    for input in FlightTour.inputs {
        launch.step(input)
        if launch.objective == .flyby { break }
    }
    try #require(launch.objective == .flyby)
    for (walk, look) in [(false, false), (true, false), (true, true)] {
        var frost = firstFrostLanding()
        let controls = OrbitControls()
        controls.look(by: [0, 190], dragging: true)
        controls.endLook()
        for _ in 0..<138 { frost.step(controls.sample(for: frost)) }
        // The automatic ease has entered the range of deliberate small tilts.
        try #require(controls.pitch > 0 && controls.pitch < 0.32)
        if look {
            controls.look(by: [0, 12], dragging: true)
            controls.endLook()
        }
        let chosen: Float = look ? controls.pitch : 0
        if walk { controls.setMove([0, 1]) }
        for _ in 0..<90 { frost.step(controls.sample(for: frost)) }
        #expect(controls.pitch == chosen)

        var flight = launch, pass = PortraitPass()
        for _ in 0..<180 {
            pass.advance(flight, turn: 0, pitch: controls.pitch)
            flight.step(.init())
        }
        let aspect: Float = 390 / 772
        let follow = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: controls.pitch, time: flight.time)
        let shot = pass.shot(flight, following: follow, aspect: aspect, pitch: controls.pitch)
        #expect((shot == follow) == look)
    }
}

@MainActor @Test func normalTiltsNewDragsAndLaterWalksKeepTheirChosenPitch() {
    let frost = firstFrostLanding()
    var encore = frost
    encore.encores = 1
    let controls = OrbitControls()
    func stays(_ flight: Flight) {
        let chosen = controls.pitch
        for _ in 0..<180 { _ = controls.sample(for: flight) }
        #expect(controls.pitch == chosen)
    }
    controls.look(by: [0, 80], dragging: true)
    controls.endLook()
    stays(frost)
    controls.look(by: [0, 190], dragging: true)
    controls.endLook()
    for _ in 0..<108 { _ = controls.sample(for: frost) }
    controls.look(by: [0, -20], dragging: true)
    stays(frost)
    for flight in [encore, arrival(.tide, delay: 0)] {
        controls.look(by: [0, 190], dragging: true)
        controls.endLook()
        stays(flight)
    }
}

@MainActor @Test func aNewLookDuringAWalkKeepsTheChosenPitch() {
    let controls = OrbitControls()
    var flight = firstFrostLanding()
    func step(_ ticks: Int) {
        for _ in 0..<ticks { flight.step(controls.sample(for: flight)) }
    }
    controls.look(by: [0, 190])
    step(30)
    controls.key("KeyW", down: true)
    step(12)
    #expect(controls.pitch < 0.75)
    controls.look(by: [0, 80])
    let chosen = controls.pitch
    step(60)
    #expect(controls.pitch == chosen)
    controls.key("KeyW", down: false)
    step(1)
    controls.gamepad(left: [0, -1], right: [0, -1], buttons: 0)
    step(120)
    controls.gamepad(left: [0, -1], right: .zero, buttons: 0)
    step(60)
    #expect(controls.pitch == -0.75)
}

@MainActor @Test func holdingTheLookGestureWinsUntilTheNextJumpToTide() throws {
    var flight = firstFrostLanding()
    let controls = OrbitControls()
    controls.look(by: [0, -190], dragging: true)
    for _ in 0..<12 { flight.step(controls.sample(for: flight)) }
    controls.setMove([0, 1])
    for _ in 0..<95 { flight.step(controls.sample(for: flight)) }
    try #require(flight.checkpoint == .frost)
    #expect(controls.pitch == -0.75)
    controls.endLook()
    controls.setMove(.zero)
    controls.setJump(true)
    controls.setJump(false)
    for _ in 0..<36 { flight.step(controls.sample(for: flight)) }
    #expect(flight.guided && flight.goal == .tide)
    #expect(abs(controls.pitch) < 0.1)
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
