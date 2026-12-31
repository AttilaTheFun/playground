import Foundation
import Testing

private extension Flight {
    func prompt(_ input: WalkControl, embedded: Bool = false) -> String {
        controlPrompt(keyboard: embedded, trial: trialPresentation, walk: input).text
    }
}

@MainActor @Test func aGamepadPilotCanFollowTheWholeFlightWithEitherActionButton() {
    for button: UInt32 in [1 << 2, 1 << 7] {
        let controls = OrbitControls()
        var flight = Flight()
        var actions = [String]()
        var jumps = 0
        var held = false
        for sample in FlightTour.inputs {
            let buttons: UInt32 = sample.jump ? 1 : sample.action ? button : 0
            controls.gamepad(left: .zero, right: .zero, buttons: buttons)
            var input = controls.sample(for: flight)
            input.move = sample.move
            if input.jump {
                #expect(flight.prompt(controls.walkControl).contains("bottom button"))
                jumps += 1
            }
            if input.action && !held {
                let pad = flight.controlPrompt(keyboard: true, trial: nil, walk: controls.walkControl)
                #expect(pad.text.contains(button == 1 << 2 ? "left face button" : "right trigger"))
                #expect(flight.prompt(.keyboard).contains(" F "))
                #expect(flight.prompt(.touch).contains(pad.action))
                #expect(!flight.prompt(.watching).contains("Tap"))
                actions.append(pad.action)
            }
            held = input.action
            flight.step(input)
        }
        #expect(jumps == 6 && actions == ["Pull", "Flip", "Ring"])
        #expect(flight.won && flight.failures == 0)
    }
}

@MainActor @Test func controllerNamesFollowTheActiveButtonAcrossACombinedHold() {
    let controls = OrbitControls()
    let labels = PadButtons(jump: "Cross", action: "R2", retry: "Triangle", face: "Square")
    func poll(_ mask: UInt32) {
        controls.gamepad(left: .zero, right: .zero, buttons: mask, labels: labels)
    }
    poll(1)
    #expect(Flight().prompt(controls.walkControl).contains("Cross"))
    var flight = Flight()
    flight.checkpoint = .ember
    flight.ground = .chime
    flight.goal = .chime
    flight.position = flight.planet(.chime).beacon
    poll(1 << 2)
    #expect(flight.prompt(controls.walkControl, embedded: true) == "Press Square to ring now")
    poll(0)
    controls.gamepad(left: [0, -1], right: .zero, buttons: 0, labels: labels)
    #expect(flight.prompt(controls.walkControl) == "Press Square to ring now")
    flight.actionLock = true
    poll(1 << 2 | 1 << 7)
    poll(1 << 7)
    #expect(flight.prompt(controls.walkControl) == "Release R2")
    controls.key("KeyF", down: true)
    poll(1 << 7)
    #expect(flight.prompt(controls.walkControl) == "Release F")
    controls.usedTouchControls()
    #expect(flight.prompt(controls.walkControl) == "Release for the next pulse")
    #expect(PadButtons(jump: "", action: "An unusually long controller label", retry: " ") == PadButtons())
}

@MainActor @Test func topButtonRetriesOnceOnlyWhereRetryIsAvailable() {
    let controls = OrbitControls()
    var missed = Flight()
    missed.ground = .tide
    func press() {
        controls.gamepad(left: .zero, right: .zero, buttons: 0)
        controls.gamepad(left: .zero, right: .zero, buttons: 1 << 3)
    }
    press()
    #expect(!controls.sample().reset)
    #expect(!controls.sample(for: missed).reset)
    press()
    #expect(!controls.sample(for: missed, allowPadRetry: false).reset)
    #expect(!controls.sample(for: missed).reset)
    press()
    #expect(!controls.sample(for: Flight()).reset)
    press()
    controls.releaseAll()
    controls.gamepad(left: .zero, right: .zero, buttons: 1 << 3)
    #expect(!controls.sample(for: missed).reset)
    press()
    #expect(missed.prompt(controls.walkControl) == "Press top button to retry")
    #expect(controls.sample(for: missed).reset)
    #expect(!controls.sample(for: missed).reset)
    var trial = Flight()
    trial.step(.init(countermelody: true))
    press()
    #expect(controls.sample(for: trial).reset)
}

@Test func allSixTrialsNameTheActiveControlWithoutChangingTheTool() {
    var flight = Flight()
    var actions = Set<PlanetID>(), jumps = Set<PlanetID>()
    for input in FlightTour.countermelody {
        if flight.objective == .trial, let id = flight.trialWorld, let trial = flight.trialPresentation {
            let pad = flight.controlPrompt(keyboard: false, trial: trial, walk: .controller)
            if pad.text.contains("right trigger"), actions.insert(id).inserted {
                #expect(pad.action == trial.tool.rawValue.capitalized)
                #expect(flight.prompt(.keyboard).contains(" F"))
                #expect(flight.prompt(.touch) == trial.hint)
            }
            if pad.text.contains("bottom button"), jumps.insert(id).inserted {
                #expect(flight.prompt(.keyboard).contains("Space"))
            }
            if pad.text.contains("Tap") || flight.prompt(.watching).contains("Tap") {
                Issue.record("Unexpected touch cue for \(id)")
                return
            }
        }
        flight.step(input)
    }
    #expect(actions == Set(PlanetID.allCases))
    #expect(jumps == [.ember, .chime])
    #expect(flight.won)
}
