import Foundation
import ShakerGeometry
import Testing

private func arrived(_ id: PlanetID, from launch: PlanetID) -> Flight {
    var flight = Flight()
    flight.ground = id
    flight.goal = id
    flight.checkpoint = launch
    flight.position = flight.planet(id).beacon
    return flight
}

@Test func tideNeedsASustainedPullAndConsumesTheGesture() {
    var flight = arrived(.tide, from: .frost)
    for _ in 0..<30 { flight.step(.init()) }
    #expect(flight.objective == .pearl && flight.objectiveTarget == flight.tidePearl)
    for _ in 0..<48 { flight.step(.init(action: true)) }
    #expect(flight.toolTarget != nil && flight.pearlCharge > 0.5)
    #expect(flight.toolAcceleration == .zero && !flight.canLaunch)
    for _ in 0..<48 { flight.step(.init()) }
    #expect(flight.pearlCharge == 0 && flight.checkpoint == .frost)
    for _ in 0..<150 { flight.step(.init(action: true)) }
    #expect(flight.pearlCharge == 1 && flight.tidePearl == nil)
    #expect(flight.ground == .tide && flight.canLaunch && flight.goal == .ember)
    #expect(flight.energy == 1 && flight.toolTarget == nil)
    flight.step(.init())
    flight.step(.init(action: true))
    #expect(flight.ground == nil && flight.toolAcceleration.length > 0)
}

@Test func chimeNeedsAFreshPressInsideTheMovingBubble() {
    var flight = arrived(.chime, from: .ember)
    for _ in 0..<130 { flight.step(.init()) }
    #expect(flight.objective == .resonance && !flight.chimeReady)
    for _ in 0..<210 where flight.chimeBubble.rate(at: flight.position) >= 0.75 {
        flight.step(.init(action: true))
    }
    #expect(flight.chimeBubble.rate(at: flight.position) < 0.75)
    #expect(flight.actionLock && !flight.chimeReady && !flight.chimeSynced && !flight.canLaunch)
    #expect(flight.hint == "Release for the next pulse")
    flight.step(.init())
    #expect(flight.chimeReady && !flight.actionLock)
    for _ in 0..<29 { flight.step(.init()) }
    #expect(flight.timeScale < 0.4)
    flight.step(.init(action: true))
    #expect(flight.chimeSynced && flight.ground == .chime && flight.canLaunch)
    #expect(flight.goal == .eclipse && flight.objective == .sling)
    #expect(flight.toolTarget != nil && flight.tool == .tether)
    for _ in 0..<24 { flight.step(.init(action: true)) }
    #expect(flight.toolTarget == nil && flight.energy == 1)
}

@Test func chimeRingsLongEnoughToStopAndTapOnTheTrailingEdge() throws {
    // This departure used to give the pilot one tick of "Tap Ring now".
    var flight = Flight()
    for input in FlightTour.inputs {
        if flight.checkpoint == .ember && flight.canLaunch && input.jump { break }
        flight.step(input)
    }
    for _ in 0..<126 { flight.step(.init()) }
    flight.step(.init(jump: true))
    for _ in 0..<1020 where flight.ground == nil { flight.step(.init()) }
    try #require(flight.ground == .chime)
    for _ in 0..<102 { flight.step(.init()) }
    for _ in 0..<220 where flight.objective != .resonance { flight.step(.init(move: [0, 1])) }
    try #require(flight.chimeReady && flight.chimeBubble.rate(at: flight.position) < 0.75)

    var quick = flight
    quick.step(.init(action: true))
    #expect(quick.chimeSynced && quick.canLaunch)
    var left = flight
    left.step(.init(jump: true))
    #expect(!left.nearBeacon && !left.chimeReady)

    for _ in 0..<36 { flight.step(.init(move: [0, 1])) }
    let snapshot = try JSONEncoder().encode(flight)
    var restored = try JSONDecoder().decode(Flight.self, from: snapshot)
    for _ in 0..<36 {
        flight.step(.init())
        restored.step(.init())
    }
    #expect(flight == restored)
    #expect(flight.timeScale == 1 && flight.chimeBubble.rate(at: flight.position) == 1)
    #expect(flight.chimeReady && flight.controlPrompt(keyboard: false, trial: nil).text == "Tap Ring now")
    #expect(flight.controlPrompt(keyboard: true, trial: nil).text == "Press F to ring now")
    restored.step(.init(action: true))
    #expect(restored.chimeSynced && restored.canLaunch)
    for _ in 0..<12 { flight.step(.init()) }
    #expect(!flight.chimeReady && flight.hint == "Wait for the bubble")
}

@Test func followTheRotatingCeilingAndDropBackToEmber() {
    for x: Float in [-1.55, 0, 1.55] {
        var flight = arrived(.ember, from: .tide)
        flight.step(.init())
        #expect(flight.objective == .cave && !flight.canLaunch)
        let ember = flight.planet(.ember)
        let angle: Float = 0.87
        let radius = (ember.radius * ember.radius - x * x).squareRoot()
        let local = EmberStrip.outward(angle) * radius + Vector3(x, 0, 0)
        flight.position = ember.center + ember.rotation.rotate(local)
        flight.up = ember.rotation.rotate(local.normalized())
        flight.normal = flight.up
        flight.forward = ember.rotation.rotate(EmberStrip.along(angle))
        #expect(flight.objective == .latch)
        flight.step(.init(action: true))
        #expect(flight.objective == .rise && flight.ground == nil && flight.inverted)
        #expect(dot(flight.toolAcceleration + flight.gravity(at: flight.position), flight.normal) < -10)
        var worstStep: Float = 0
        for _ in 0..<175 {
            let up = flight.up
            flight.step(.init())
            worstStep = max(worstStep, (flight.up - up).length)
        }
        #expect(worstStep < 0.024 && dot(flight.up, flight.normal) > 0.99)
        #expect(flight.onStrip && flight.objective == .ceiling)
        let world = flight.planet(.ember)
        let contact = EmberStrip(point: world.rotation.inverse.rotate(flight.position - world.center))
        #expect(abs(contact.radius - (world.radius + 3.8)) < 0.001)
        #expect(abs(contact.x) <= 0.43 && abs(contact.angle - angle) < 0.01)
        for _ in 0..<310 where !flight.emberBell { flight.step(.init(move: [0, 1])) }
        #expect(flight.objective == .drop && flight.ceilingBell == nil && !flight.canLaunch)
        flight.step(.init(jump: true))
        #expect(!flight.inverted && flight.ground == nil && flight.toolTarget == nil)
        for _ in 0..<210 where flight.ground == nil { flight.step(.init()) }
        #expect(flight.ground == .ember && flight.objective == .beacon)
        #expect(dot(flight.normal, flight.position - flight.planet(.ember).center) > 6)
    }
}

@Test func releaseTheStripOrResetDuringTheFlip() {
    var flight = arrived(.ember, from: .tide)
    flight.position = flight.caveEntrance
    flight.step(.init(action: true))
    for _ in 0..<40 { flight.step(.init()) }
    var branch = flight
    flight.step(.init(action: true))
    for _ in 0..<180 where flight.ground == nil { flight.step(.init(action: true)) }
    #expect(flight.ground == .ember && !flight.emberBell && !flight.inverted)
    branch.step(.init(reset: true))
    #expect(branch.ground == .tide && branch.goal == .ember && !branch.inverted)
    #expect(branch.canLaunch && branch.toolTarget == nil)
}
