import Foundation
import Testing

@MainActor @Test func orbitHoldsControlsPerDeviceAndCatchesShortTaps() {
    let c = OrbitControls()
    c.setJump(true)
    c.setJump(false)
    c.key("KeyF", down: true)
    c.key("KeyF", down: false)
    #expect(c.sample() == FlightInput(jump: true, action: true))
    #expect(c.sample() == FlightInput())

    c.setAction(true)
    c.key("MouseRight", down: true)
    c.setAction(false)
    #expect(c.sample().action)
    #expect(c.sample().action)
    c.key("MouseRight", down: false)
    #expect(!c.sample().action)

    c.key("Digit3", down: true)
    c.key("KeyR", down: true)
    #expect(c.sample() == FlightInput(reset: true, tool: .anchor))
    c.key("KeyR", down: true)
    #expect(c.sample() == FlightInput())
}

@MainActor @Test func orbitNormalizesMovementAndReleasesOnFocusLoss() {
    let c = OrbitControls()
    c.key("KeyW", down: true)
    c.key("KeyD", down: true)
    let move = c.sample().move
    #expect(abs(move.x - 0.7071) < 0.001 && move.x == move.y)
    c.releaseAll()
    c.setMove([0, 1])
    #expect(c.sample().move == [0, 1])
    c.setMove([.nan, 1])
    c.look(by: [.infinity, 0])
    #expect(c.sample() == FlightInput())
    c.gamepad(left: [0, -1], right: [1, 0], buttons: 1)
    c.setAction(true)
    c.setMove([1, 0])
    c.key("KeyT", down: true)
    c.reset()
    c.releaseAll()
    #expect(c.nextCommand() == nil)
    #expect(c.sample() == FlightInput())
}

@MainActor @Test func orbitIntegratesPointerDeltasAcrossSimulationTicks() {
    let c = OrbitControls()
    c.look(by: [42, -40])
    let turn = (0..<32).reduce(Float.zero) { total, _ in total + c.sample().turn }
    #expect(abs(turn * (Flight.dt * 2.8) - 0.210) < 0.0001)
    #expect(c.sample().turn == 0)
    #expect(c.pitch < 0)
    c.look(by: [5000, 5000])
    #expect(c.pitch <= 0.75)
    c.reset()
    #expect(c.sample().reset)
    #expect(c.pitch == 0)
    #expect(c.sample().turn == 0)
}

@MainActor @Test func orbitStandardPadDrivesFlightAndQueuesOnlyCommandEdges() {
    let c = OrbitControls()
    c.gamepad(left: [0.06, 0.02], right: [0.09, -0.03], buttons: 0)
    #expect(c.sample() == FlightInput())
    let buttons: UInt32 = 1 | (1 << 7) | (1 << 9) | (1 << 15)
    for _ in 0..<3 { c.gamepad(left: [0, -1], right: [-1, 0], buttons: buttons) }
    #expect(c.nextCommand() == .confirm)
    #expect(c.nextCommand() == .pause)
    #expect(c.nextCommand() == nil)
    #expect(c.sample() == FlightInput(move: [0, 1], turn: -1, jump: true, action: true, tool: .repel))
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    #expect(c.sample() == FlightInput())
}

@MainActor @Test func orbitHeldGamepadButtonsDoNotRepeatAcrossMenus() {
    let c = OrbitControls()
    for button: UInt32 in [1, 1 << 9] {
        c.gamepad(left: .zero, right: .zero, buttons: button)
        #expect(c.nextCommand() == (button == 1 ? .confirm : .pause))
        c.releaseAll()
        c.gamepad(left: .zero, right: .zero, buttons: button)
        #expect(c.nextCommand() == nil)
        #expect(!c.sample().jump)
        c.gamepad(left: .zero, right: .zero, buttons: 0)
        c.gamepad(left: .zero, right: .zero, buttons: button)
        #expect(c.nextCommand() != nil)
        c.releaseAll()
    }
}

@MainActor @Test func orbitTapAndSpaceLaunchTheSameFlight() {
    let tap = OrbitControls()
    let key = OrbitControls()
    var a = Flight()
    var b = Flight()
    tap.setJump(true)
    tap.setJump(false)
    key.key("Space", down: true)
    for _ in 0..<30 {
        a.step(tap.sample())
        b.step(key.sample())
    }
    #expect(a.airTime > 0)
    #expect(a.position == b.position)
    #expect(a.velocity == b.velocity)
}

@MainActor @Test func aFastSecondSpacePressStillFiresOneMidairImpulse() {
    for takeover in [false, true] {
        var flight = Flight()
        let c = OrbitControls()
        if takeover {
            flight.step(.init(jump: true))
            c.releaseAll()
        } else {
            c.key("Space", down: true)
            flight.step(c.sample(for: flight))
            c.key("Space", down: false)
        }
        // The second press and its release arrive before the next tick.
        c.key("Space", down: true)
        c.key("Space", down: false)
        var impulses: [Float] = []
        for _ in 0..<6 {
            let input = flight.activating(c.sample(for: flight)) { _, _, _, air in 4 * air }
            if let impulse = input.airImpulse { impulses.append(impulse) }
            flight.step(input)
        }
        #expect(impulses == [4])
        #expect(!flight.jumpHeld)
    }
}

@MainActor @Test func aGravityHoldCanChangeDevicesWithoutRetriggering() {
    let c = OrbitControls()
    let trigger: UInt32 = 1 << 7
    c.key("KeyF", down: true)
    #expect(c.sample().action)
    c.gamepad(left: .zero, right: .zero, buttons: trigger)
    c.key("KeyF", down: false)
    #expect(c.sample().action)
    // Release the last device, then press again between samples.
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    c.gamepad(left: .zero, right: .zero, buttons: trigger)
    #expect(!c.sample().action)
    #expect(c.sample().action)
    #expect(c.sample().action)
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    #expect(!c.sample().action)
}

@MainActor @Test func aQuickTriggerRetryCanRingChimeAfterAnEarlyPress() throws {
    var flight = Flight()
    flight.checkpoint = .ember
    flight.ground = .chime
    flight.goal = .chime
    flight.position = flight.planet(.chime).beacon
    let c = OrbitControls()
    let trigger: UInt32 = 1 << 7
    for _ in 0..<120 { flight.step(c.sample(for: flight)) }
    try #require(flight.objective == .resonance && !flight.chimeReady)
    c.gamepad(left: .zero, right: .zero, buttons: trigger)
    for _ in 0..<160 { flight.step(c.sample(for: flight)) }
    try #require(flight.actionLock && !flight.chimeSynced)
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    c.gamepad(left: .zero, right: .zero, buttons: trigger)
    flight.step(c.sample(for: flight))
    #expect(flight.chimeReady)
    flight.step(c.sample(for: flight))
    #expect(flight.chimeSynced && flight.checkpoint == .chime)
}

@MainActor @Test func twoQuickTapsStayDistinctAndDoNotLeakAcrossInterruptions() {
    let c = OrbitControls()
    for _ in 0..<2 {
        c.setJump(true)
        c.setJump(false)
        c.key("MouseRight", down: true)
        c.key("MouseRight", down: false)
    }
    let tap = FlightInput(jump: true, action: true)
    #expect(c.sample() == tap)
    #expect(c.sample() == FlightInput())
    #expect(c.sample() == tap)
    c.setJump(true)
    c.setJump(false)
    c.setAction(true)
    c.setAction(false)
    #expect(c.sample() == FlightInput())
    c.releaseAll()
    #expect(c.sample() == FlightInput())
    #expect(c.nextCommand() == nil)
    c.setJump(true)
    c.setJump(false)
    c.reset()
    #expect(c.sample() == FlightInput(reset: true))
    #expect(c.sample() == FlightInput())
}

@MainActor @Test func theEmbeddedFlightNamesTheKeyThatPullsFlipsAndRings() {
    let controls = OrbitControls()
    var flight = Flight()
    var actions = [String]()
    var held = false
    for sample in FlightTour.inputs {
        controls.key("Space", down: sample.jump)
        controls.key("KeyF", down: sample.action)
        var input = controls.sample()
        input.move = sample.move  // Keep the recording's precise analog steering.
        if !held && input.action {
            let keys = flight.controlPrompt(keyboard: true, trial: nil)
            let touch = flight.controlPrompt(keyboard: false, trial: nil)
            #expect(keys.text.contains(" F "))
            #expect(touch.text.contains(touch.action))
            #expect(keys.action == touch.action)
            actions.append(keys.action)
        }
        held = input.action
        flight.step(input)
    }
    #expect(actions == ["Pull", "Flip", "Ring"])
    #expect(flight.won && flight.failures == 0)
}
