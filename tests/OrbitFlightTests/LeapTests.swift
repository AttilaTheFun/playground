import Foundation
import ShakerGeometry
import Testing

@Test func firstLeapCrossesMovingTimeFieldAndLandsFacingTheBeacon() {
    var flight = Flight()
    flight.step(.init(jump: true))
    #expect(flight.ground == nil && flight.guided)
    #expect(flight.hint == "Coast through the time bubble")
    #expect(flight.bubbleTint == 0)
    var slowest: Float = 1
    var shades: Set<Int> = []
    var greatestRoll: Float = 0
    for _ in 0..<360 {
        let before = flight.up
        flight.step(.init(jump: true))
        shades.insert(flight.bubbleTint)
        slowest = min(slowest, flight.timeScale)
        greatestRoll = max(greatestRoll, (flight.up - before).length)
        if flight.ground != nil { break }
    }
    #expect(flight.ground == .frost)
    #expect(shades == Set(0...5) && flight.bubbleTint == 0)
    #expect((230...295).contains(flight.tick))
    #expect(slowest <= 0.57 && flight.time - flight.localTime > 0.32)
    #expect(greatestRoll < 0.024)
    let beacon = flight.destination - flight.position
    #expect(dot(beacon, flight.forward) > 3 && abs(dot(beacon, flight.right)) < 0.45)
    for _ in 0..<95 { flight.step(.init(move: [0, 1], jump: true)) }
    #expect(flight.ground == .frost && flight.checkpoint == .frost)
    #expect(flight.lit == [.meadow, .frost] && flight.goal == .tide)
    for _ in 0..<210 { flight.step(.init()) }
    #expect(abs(dot(flight.destination - flight.position, flight.right)) < 0.4)
}

@Test func leavingTheBellAndFlyingTrialsKeepTheirOwnDirections() {
    var flight = Flight()
    var first = false
    var later = false
    for input in FlightTour.inputs {
        flight.step(input)
        if flight.checkpoint == .meadow, flight.guided { first = first || flight.bubbleTint == 5 }
        if flight.checkpoint == .frost, flight.guided {
            later = true
            #expect(flight.hint == "Steer gently to land" && flight.bubbleTint == 0)
            break
        }
    }
    #expect(first && later)
    var trial = Flight()
    for input in FlightTour.countermelody.prefix(640) {
        trial.step(input)
        if trial.firstTransfer || trial.bubbleTint != 0 {
            Issue.record("Ordinary travel instructions took over a gravity trial")
            return
        }
    }
}

@Test func runningAndStandingJumpsRemainPlayableAtDifferentOrbitPhases() {
    for delay in [0, 240, 1200, 2400] {
        var start = Flight()
        for _ in 0..<delay { start.step(.init()) }
        for steps in [0, 20, 50, 80, 106, 126] {
            for held: Float in [0, 1] {
                var flight = start
                for _ in 0..<steps { flight.step(.init(move: [0, 1])) }
                flight.step(.init(move: [0, steps > 0 ? 1 : 0], jump: true))
                #expect(flight.guided)
                for _ in 0..<360 where flight.ground == nil { flight.step(.init(move: [0, held])) }
                #expect(flight.ground == .frost)
                for _ in 0..<180 where flight.goal == .frost { flight.step(.init(move: [0, 1])) }
                #expect(flight.checkpoint == .frost, "delay \(delay), run \(steps), held \(held)")
            }
        }
    }
}

@Test func aLateRunningLeapStillLeadsToTheFirstBeacon() throws {
    var flight = Flight()
    for _ in 0..<(180 * 120) { flight.step(.init()) }
    #expect(abs(flight.localTime - flight.time) < 0.0001)
    for _ in 0..<126 { flight.step(.init(move: [0, 1])) }
    flight.step(.init(jump: true))
    for _ in 0..<155 { flight.step(.init(move: [0, 1])) }
    let snapshot = try JSONEncoder().encode(flight)
    var restored = try JSONDecoder().decode(Flight.self, from: snapshot)
    for _ in 0..<450 where flight.goal == .frost {
        flight.step(.init(move: [0, 1]))
        restored.step(.init(move: [0, 1]))
    }
    #expect(flight == restored && flight.failures == 0)
    #expect(flight.ground == .frost && flight.goal == .tide && flight.canLaunch)
}

@Test func surfaceMotionAndAdditiveGravitySurviveTakeoff() {
    var flight = Flight()
    flight.position = [9, 0, 0]
    flight.normal = [1, 0, 0]
    flight.up = flight.normal
    flight.step(.init(jump: true))
    let world = flight.planet(.meadow)
    let inherited = world.surfaceVelocity(at: flight.position)
    #expect(inherited.length > 0.5)
    #expect((flight.velocity - inherited - flight.normal * 5.2).length < 0.0001)
    let point = flight.position
    let total = flight.planets.map { $0.acceleration(at: point) }.reduce(.zero, +)
    #expect((flight.gravity(at: point) - total).length < 0.0001)
    #expect((total - world.acceleration(at: point)).length > 0.1)
}

@Test func feetStayOnTheSurfaceAcrossBothPoles() {
    var flight = Flight()
    var south: Float = 1
    for _ in 0..<1500 {
        flight.step(.init(move: [0, 1]))
        let body = flight.planet(.meadow)
        south = min(south, flight.normal.y)
        #expect(abs((flight.position - body.center).length - body.radius) < 0.0001)
        #expect(abs(dot(flight.forward, flight.up)) < 0.0001)
    }
    #expect(south < -0.95 && flight.walkDistance > 65)
}

@Test func aSnapshotInSlowTimeCanReplayOrBranchWithoutLosingMomentum() throws {
    var original = Flight()
    original.step(.init(jump: true))
    for _ in 0..<130 { original.step(.init()) }
    #expect(original.timeScale < 0.7)
    let bytes = try JSONEncoder().encode(original)
    var restored = try JSONDecoder().decode(Flight.self, from: bytes)
    var branch = restored
    for _ in 0..<150 {
        original.step(.init())
        restored.step(.init())
        branch.step(.init(move: [1, 0]))
    }
    #expect(original == restored && original.ground == .frost)
    #expect((branch.position - original.position).length > 1)
    branch.step(.init(reset: true))
    #expect(branch.ground == .meadow && branch.canLaunch)
}
