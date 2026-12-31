import Foundation
import Testing

@MainActor @Test func canceledTouchesReleaseOnlyTheirOwnControls() {
    let c = OrbitControls()
    c.setMove([0, -1])
    c.setAction(true)
    c.gamepad(left: [0, -1], right: .zero, buttons: 1 << 7)
    #expect(c.sample() == FlightInput(action: true))

    // The pointer cancellation notice can precede SwiftUI's gesture reset.
    // No new pad event arrives while the stick and trigger are steady.
    c.release(.secondary)
    #expect(c.sample() == FlightInput(action: true))
    c.release(.move)
    c.release(.gravity)
    for _ in 0..<4 { #expect(c.sample() == FlightInput(move: [0, 1], action: true)) }
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    #expect(c.sample() == FlightInput())

    c.key("KeyW", down: true)
    c.key("MouseRight", down: true)
    c.setAction(true)
    #expect(c.sample() == FlightInput(move: [0, 1], action: true))
    c.release(.secondary)
    #expect(c.sample() == FlightInput(move: [0, 1], action: true))
    c.release(.gravity)
    #expect(c.sample() == FlightInput(move: [0, 1]))
    c.key("KeyW", down: false)
    #expect(c.sample() == FlightInput())
}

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

@MainActor @Test func controllerRefocusRequiresANewPressToBranchAndNeutralSticksToMove() {
    let c = OrbitControls()
    c.changeStage(theater: true)
    c.loseFocus()
    let face: UInt32 = 1 << 2
    c.gamepad(left: [0, -1], right: [1, 0], buttons: face)
    #expect(c.nextCommand() == nil)
    #expect(c.theaterCamera.move == .zero && c.theaterCamera.look == .zero)

    // A fresh seek, a centered stick and a held button are independent.
    c.gamepad(left: [0, -0.05], right: [0.8, 0], buttons: face | (1 << 15))
    #expect(c.nextCommand() == .seek(120))
    c.gamepad(left: [0, -1], right: [0.9, 0], buttons: face)
    #expect(c.theaterCamera.move == [0, 1] && c.theaterCamera.look == .zero)
    #expect(c.nextCommand() == nil)
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    c.gamepad(left: .zero, right: [1, 0], buttons: face)
    #expect(c.theaterCamera.look == [1, 0])
    #expect(c.nextCommand() == .playHere)
}

@MainActor @Test func refocusingIntoPauseSuppressesHeldConfirmWithoutBlockingOtherDevices() {
    let c = OrbitControls()
    c.loseFocus()
    c.changeStage(theater: false)
    c.gamepad(left: .zero, right: .zero, buttons: 1)
    #expect(c.nextCommand() == nil)
    #expect(c.sample() == FlightInput())
    c.key("Enter", down: true)
    #expect(c.nextCommand() == .confirm)
    c.changeStage(theater: false)
    c.setJump(true)
    #expect(c.sample().jump)
    c.setJump(false)
    c.gamepad(left: .zero, right: .zero, buttons: 1)
    #expect(c.sample() == FlightInput())
    c.gamepad(left: .zero, right: .zero, buttons: 0)
    c.gamepad(left: .zero, right: .zero, buttons: 1)
    #expect(c.nextCommand() == .confirm)
    #expect(c.sample().jump)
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
    #expect(flight.switchableTool == .attract)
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
            #expect(flight.switchableTool == nil)
            actions.append(keys.action)
        }
        held = input.action
        flight.step(input)
    }
    #expect(actions == ["Pull", "Flip", "Ring"])
    #expect(flight.switchableTool == flight.tool)
    #expect(flight.won && flight.failures == 0)
}

@MainActor @Test func theaterTransportUsesOneEdgePerPressOnEitherDevice() {
    let controls = OrbitControls()
    controls.changeStage(theater: true)
    let bindings: [(String, UInt32, OrbitCommand)] = [
        ("KeyJ", 1 << 14, .seek(-120)), ("KeyL", 1 << 15, .seek(120)),
        ("KeyR", 1 << 3, .lastJump), ("Space", 1, .playPause), ("KeyF", 1 << 2, .playHere),
    ]
    for (key, button, command) in bindings {
        for _ in 0..<4 { controls.key(key, down: true) }
        controls.key(key, down: false)
        #expect(controls.nextCommand() == command)
        #expect(controls.nextCommand() == nil)
        for _ in 0..<4 { controls.gamepad(left: .zero, right: .zero, buttons: button) }
        controls.gamepad(left: .zero, right: .zero, buttons: 0)
        #expect(controls.nextCommand() == command)
        #expect(controls.nextCommand() == nil)
    }
    #expect(controls.sample() == FlightInput())
}

@MainActor @Test func theaterKeepsHeldAndCancelledCommandsOutOfTheNextFlight() {
    let controls = OrbitControls()
    let face: UInt32 = 1 << 2
    controls.gamepad(left: .zero, right: .zero, buttons: face)
    controls.changeStage(theater: true)
    controls.gamepad(left: .zero, right: .zero, buttons: face)
    #expect(controls.nextCommand() == nil)
    controls.gamepad(left: .zero, right: .zero, buttons: 0)
    controls.gamepad(left: .zero, right: .zero, buttons: face)
    #expect(controls.nextCommand() == .playHere)
    controls.changeStage(theater: false)
    controls.gamepad(left: .zero, right: .zero, buttons: face)
    #expect(controls.sample() == FlightInput())
    controls.gamepad(left: .zero, right: .zero, buttons: 0)
    controls.gamepad(left: .zero, right: .zero, buttons: face)
    #expect(controls.sample().action)

    controls.changeStage(theater: true)
    for key in ["KeyR", "KeyL", "Space", "KeyF", "KeyT"] { controls.key(key, down: true) }
    #expect(controls.nextCommand(exporting: true) == nil)
    #expect(controls.nextCommand() == nil)
    controls.key("Escape", down: true)
    controls.gamepad(left: .zero, right: .zero, buttons: 1 << 3)
    #expect(controls.nextCommand(exporting: true) == .back)
    #expect(controls.nextCommand() == nil)
    controls.key("KeyJ", down: true)
    controls.releaseAll()
    #expect(controls.nextCommand() == nil)
    controls.key("KeyR", down: true)
    #expect(controls.nextCommand() == .lastJump)
}

@MainActor @Test func theaterLooksOnBothAxesWithoutChangingFlightPitch() {
    let controls = OrbitControls()
    controls.look(by: [0, 80])
    let pitch = controls.pitch
    controls.changeStage(theater: true)
    controls.gamepad(left: [0, -1], right: [0, 1], buttons: 0)
    #expect(controls.theaterCamera.move == [0, 1])
    #expect(controls.theaterCamera.look == [0, 1])
    controls.gamepad(left: .zero, right: [0.01, 0.02], buttons: 0)
    #expect(controls.theaterCamera.look == .zero)
    controls.key("ArrowUp", down: true)
    controls.key("KeyD", down: true)
    #expect(controls.theaterCamera.look == [0, -1])
    #expect(controls.theaterCamera.move == [1, 0])
    controls.changeStage(theater: false)
    #expect(controls.pitch == pitch && controls.sample() == FlightInput())
}
