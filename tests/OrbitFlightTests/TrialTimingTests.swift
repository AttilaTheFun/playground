import Foundation
import ShakerGeometry
import Testing

/// Give a player a third of a second to react after seeing each fresh cue.
@Test func displayedTrialCuesLastLongEnoughToActOn() throws {
    var flight = Flight()
    var ready = false
    var seen: Set<PlanetID> = []
    var chimes = 0
    for input in FlightTour.countermelody {
        flight.step(input)
        let fresh = !ready && flight.trialReady
        ready = flight.trialReady
        guard fresh, let id = flight.trialWorld else { continue }
        seen.insert(id)
        let held = id == .meadow || id == .frost || id == .ember
        var branch = flight
        for _ in 0..<40 where branch.trialReady { branch.step(.init(action: held)) }
        try #require(branch.trialReady, "Cue on \(id) ended after \(branch.tick - flight.tick) ticks")
        switch id {
        case .meadow:
            branch.step(.init())
            #expect(branch.ground == nil)
        case .frost:
            branch.step(.init())
            #expect(branch.countermelody?.ice.completed != flight.countermelody?.ice.completed)
        case .tide:
            branch.step(.init(action: true))
            #expect(branch.countermelody?.current.pulling == true)
        case .ember:
            branch.step(.init())
            #expect(branch.countermelody?.swing.crossed == true)
        case .chime:
            chimes += 1
            if flight.countermelody?.pulse.atPole == true {
                branch.step(.init(jump: true))
                #expect(branch.guided)
            } else {
                branch.step(.init(action: true))
                #expect(branch.countermelody?.pulse.completed != flight.countermelody?.pulse.completed)
            }
        case .eclipse:
            branch.step(.init(action: true))
            #expect(branch.toolAcceleration.length > 0)
        }
    }
    #expect(seen == Set(PlanetID.allCases) && chimes == 3)
}

/// A real late departure where the pilot used to brush Frost's first
/// plate sideways and see the Anchor prompt for less than one frame.
@Test func anEightWayApproachCanReactToTheFirstAnchorPrompt() throws {
    var flight = Flight()
    for input in FlightTour.inputs { flight.step(input) }
    func hold(_ ticks: Int, _ input: FlightInput = .init()) {
        for _ in 0..<ticks { flight.step(input) }
    }
    func direction() -> FlightInput {
        let d = flight.objectiveTarget - flight.position
        let angle = atan2(dot(d, flight.forward), dot(d, flight.right))
        let steps = (angle * 8 / (2 * .pi)).rounded()
        let snapped = steps * 2 * .pi / 8
        return FlightInput(move: [cos(snapped), sin(snapped)])
    }
    func approach(until reached: (Flight) -> Bool) {
        var last = FlightInput()
        for _ in 0..<100 where !reached(flight) {
            last = direction()
            hold(6, last)
        }
        hold(36, last)
    }

    hold(11_158)
    hold(1, .init(countermelody: true))
    for _ in 0..<145 where !flight.trialReady { hold(1, .init(action: true)) }
    hold(36, .init(action: true))
    hold(1)
    var last = FlightInput()
    for tick in 0..<480 where flight.ground == nil {
        if tick.isMultiple(of: 6) { last = direction() }
        hold(1, last)
    }
    try #require(flight.canLaunch)
    hold(150)
    hold(1, .init(jump: true))
    for _ in 0..<1100 where flight.ground == nil { hold(1) }
    hold(36)
    approach { $0.objective != .beacon }
    try #require(flight.trialWorld == .frost)
    approach { $0.countermelody?.ice.inviting($0) == true }
    #expect(flight.countermelody?.ice.touching(flight) == true)
    hold(113, .init(action: true))
    hold(1)
    #expect(flight.countermelody?.ice.completed == 1)
}
