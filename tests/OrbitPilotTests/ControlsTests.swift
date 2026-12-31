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
