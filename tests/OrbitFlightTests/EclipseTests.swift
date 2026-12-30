import Foundation
import ShakerGeometry
import Testing

private func atChime() -> Flight {
    var flight = Flight()
    for _ in 0..<480 { flight.step(.init()) }
    flight.goal = .eclipse
    flight.ground = .chime
    flight.checkpoint = .chime
    flight.lit = [.meadow, .frost, .tide, .ember, .chime]
    flight.position = flight.planet(.chime).beacon
    flight.forward = Vector3(-0.89, 0, 0.456).normalized()
    return flight
}

@Test func gravityBendsTheEclipseTransferBackToMeadow() {
    var base = atChime()
    for _ in 0..<4 {
        for held: Float in [0, 1] {
            var flight = base
            flight.step(.init(jump: true))
            #expect(flight.guided)
            let outgoing = flight.velocity.normalized()
            var incoming = outgoing
            var peakIntensity: Float = 0
            for _ in 0..<880 where flight.ground == nil {
                incoming = flight.velocity.normalized()
                flight.step(.init(move: [0, held]))
                peakIntensity = max(peakIntensity, flight.eclipseIntensity)
            }
            #expect(flight.ground == .meadow && flight.goal == .meadow && !flight.won)
            #expect(peakIntensity > 0.8 && peakIntensity < 1)
            #expect(flight.closestApproach > flight.planet(.eclipse).radius + 0.5)
            #expect(flight.lit.contains(.eclipse))
            #expect(dot(outgoing, incoming) < 0)
            #expect(flight.failures == 0)
        }
        for _ in 0..<753 { base.step(.init()) }
    }
}

@Test func replayACapturedFlybyAndBranchToEscape() throws {
    var flight = atChime()
    flight.step(.init(jump: true))
    for _ in 0..<12 { flight.step(.init()) }
    let bytes = try JSONEncoder().encode(flight)
    var replay = try JSONDecoder().decode(Flight.self, from: bytes)
    var escape = replay
    for _ in 0..<750 where flight.ground == nil {
        let input = FlightInput(move: [1, 0])
        flight.step(input)
        replay.step(input)
    }
    #expect(replay == flight)
    #expect(flight.ground == .chime && flight.goal == .eclipse && flight.failures == 1)
    #expect(flight.lastLoss == .eclipse && flight.recoveryHint != nil)
    #expect(flight.closestApproach < flight.planet(.eclipse).radius + 0.2)
    #expect(!flight.lit.contains(.eclipse) && flight.canLaunch)
    for _ in 0..<750 where escape.ground == nil { escape.step(.init()) }
    #expect(escape.ground == .meadow && escape.goal == .meadow && escape.failures == 0)
}
