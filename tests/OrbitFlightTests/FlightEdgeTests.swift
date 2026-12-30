import Foundation
import ShakerGeometry
import Testing

@Test func theLastTickOfALaunchPromptStillGetsItsGuidedLeap() throws {
    for id in PlanetID.allCases where id != .eclipse {
        for way: Float in [-1, 1] {
            var walking = Flight()
            walking.checkpoint = id
            walking.goal = try #require(PlanetID(rawValue: id.rawValue + 1))
            walking.step(.init(reset: true))
            var edge = walking
            for _ in 0..<240 where walking.canLaunch {
                edge = walking
                walking.step(.init(move: [0, way]))
            }
            #expect(edge.canLaunch && walking.objective == .returnToPad)
            for forward: Float in [0, 1] {
                var flight = edge
                flight.step(.init(move: [0, way], jump: true))
                #expect(flight.guided)
                for _ in 0..<1000 where flight.ground == nil {
                    flight.step(.init(move: [0, forward], jump: true))
                }
                let expected = id == .chime ? PlanetID.meadow : walking.goal
                #expect(flight.ground == expected && flight.failures == 0,
                        "last tick on \(id), approach \(way), held forward \(forward)")
            }
        }
    }
}

@Test func resetWaitsForHeldActionsToBeReleased() {
    var flight = Flight()
    flight.step(.init(jump: true))
    for _ in 0..<32 { flight.step(.init(jump: true, action: true, tool: .repel)) }
    flight.step(.init(jump: true, action: true, reset: true))
    for _ in 0..<80 { flight.step(.init(jump: true, action: true)) }
    #expect(flight.ground == .meadow && flight.energy == 1 && flight.toolTarget == nil)
    flight.step(.init())
    flight.step(.init(action: true))
    #expect(flight.ground == nil && flight.toolTarget != nil && flight.energy < 1)
}

@Test func aOneSecondReactionWindowForDevicePrompts() {
    var base = Flight()
    var approach = FlightInput()
    for signal: FlightObjective in [.pearl, .latch, .resonance] {
        while base.objective != signal && base.tick < FlightTour.inputs.count {
            approach = FlightTour.inputs[base.tick]
            base.step(approach)
        }
        #expect(base.objective == signal && approach.move.y > 0.9)
        for delay in [0, 30, 60, 120] {
            var flight = base
            for _ in 0..<delay { flight.step(approach) }
            #expect(flight.objective == signal)
            switch signal {
            case .pearl:
                for _ in 0..<95 { flight.step(.init(move: approach.move, action: true)) }
                #expect(flight.checkpoint == .tide && flight.pearlCharge == 1)
            case .latch:
                flight.step(.init(move: approach.move, action: true))
                for _ in 0..<480 where !flight.emberBell { flight.step(approach) }
                #expect(flight.onStrip && flight.emberBell)
            case .resonance:
                for _ in 0..<300 where !flight.chimeReady { flight.step(.init()) }
                flight.step(.init(action: true))
                #expect(flight.chimeSynced && flight.canLaunch)
            default: break
            }
        }
        var passing = base
        for _ in 0..<1200 where passing.objective == signal { passing.step(approach) }
        #expect(passing.objective != signal && !passing.inverted)
    }
}

@Test func theLastVisibleChimePulseAcceptsATap() {
    var flight = Flight()
    flight.ground = .chime
    flight.goal = .chime
    flight.checkpoint = .ember
    flight.position = flight.planet(.chime).beacon
    var lastPulse = flight
    for _ in 0..<160 where flight.chimeReady {
        lastPulse = flight
        flight.step(.init())
    }
    #expect(lastPulse.chimeReady && !flight.chimeReady)
    lastPulse.step(.init(action: true))
    #expect(lastPulse.chimeSynced && lastPulse.checkpoint == .chime)
}
