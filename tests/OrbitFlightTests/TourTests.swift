import Foundation
import ShakerGeometry
import Testing

@Test func aRecordedControllerRunLightsEveryBeaconAndRestoresDawn() throws {
    var flight = Flight()
    var checkpoints = [flight.checkpoint]
    var landings: [PlanetID] = []
    var restore: Data?
    var maxRoll: Float = 0
    for input in FlightTour.inputs {
        let ground = flight.ground
        let up = flight.up
        flight.step(input)
        if let id = flight.ground, ground == nil { landings.append(id) }
        if flight.checkpoint != checkpoints.last { checkpoints.append(flight.checkpoint) }
        maxRoll = max(maxRoll, (flight.up - up).length)
        if flight.objective == .rise && restore == nil { restore = try JSONEncoder().encode(flight) }
    }
    #expect(checkpoints == [.meadow, .frost, .tide, .ember, .chime, .meadow])
    // Ember has three contacts, on the floor, on the ceiling, and back on the floor.
    #expect(landings == [.frost, .tide, .ember, .ember, .ember, .chime, .meadow])
    #expect(flight.lit == Set(PlanetID.allCases))
    #expect(flight.pearlCharge == 1 && flight.emberBell && flight.chimeSynced)
    #expect(flight.won && flight.dawn == 1 && flight.failures == 0)
    #expect(flight.dawnTicks == flight.tick - 4685)
    #expect(maxRoll < 0.024 && flight.speed < 0.001)
    var branch = try JSONDecoder().decode(Flight.self, from: #require(restore))
    for input in FlightTour.inputs.dropFirst(branch.tick) { branch.step(input) }
    #expect(branch == flight)
    flight.step(.init(reset: true))
    #expect(flight.won && flight.dawn == 1 && flight.dawnTicks == branch.dawnTicks + 1)
}

@Test func theDawnCameraKeepsItsFirstHeadingUntilTheNextJourney() throws {
    for route in [FlightTour.inputs, FlightTour.countermelody] {
        var flight = Flight()
        #expect(flight.dawnForward == nil)
        for input in route where !flight.won { flight.step(input) }
        let heading = try #require(flight.dawnForward)
        let start = flight.planet(.meadow).rotation.rotate(heading)
        #expect((start - flight.forward).length < 0.001 && flight.dawnTicks == 0)
        for _ in 0..<130 { flight.step(.init(turn: 1)) }
        #expect(flight.forward != start && flight.dawnForward == heading)
        let data = try JSONEncoder().encode(flight)
        var branch = try JSONDecoder().decode(Flight.self, from: data)
        #expect(branch.dawnForward == heading)
        branch.step(.init(encore: true))
        flight.step(.init(countermelody: true))
        #expect(branch.dawnForward == nil && flight.dawnForward == nil)
    }
}

@Test func changingTheStartTimeLeavesTheWholeRouteOpen() {
    for delay in [0, 120, 720, 1200, 2400, 3900] {
        var flight = Flight()
        for _ in 0..<delay { flight.step(.init()) }
        var tour = FlightTour()
        for _ in 0..<5600 where !flight.won { flight.step(tour.input(for: flight)) }
        #expect(flight.won && flight.failures == 0, "delay \(delay), stopped at \(flight.objective)")
    }
}

@Test func skippingTheDeviceCannotLightTide() {
    var flight = Flight()
    for var input in FlightTour.inputs {
        input.action = false
        flight.step(input)
    }
    #expect(flight.checkpoint == .frost && flight.goal == .tide)
    #expect(flight.pearlCharge == 0 && flight.tidePearl != nil && !flight.won)
}

@Test func walkToEveryHiddenOvertoneAndPlayAnEncore() {
    var flight = Flight()
    var tour = FlightTour()
    var returning: PlanetID?
    func walk(toward point: Vector3) -> FlightInput {
        let delta = point - flight.position
        let x = dot(delta, flight.right), y = dot(delta, flight.forward)
        let length = max(0.01, (x * x + y * y).squareRoot())
        return FlightInput(move: [x / length, y / length])
    }

    flight.step(.init(encore: true))
    #expect(flight.encores == 0 && flight.secretLocation(.eclipse) == nil)
    for _ in 0..<9000 where !flight.won {
        if let id = flight.ground, id == flight.checkpoint, let note = flight.secretLocation(id) {
            let proximity = flight.secretProximity
            flight.step(walk(toward: note))
            if flight.secrets.contains(id) {
                #expect(proximity > 0.98 && flight.secretLocation(id) == nil)
                #expect(flight.lastDiscovery == id && flight.discoveryAge == 0)
                returning = id
            }
        } else if let id = returning {
            let beacon = flight.planet(id).beacon
            if (flight.position - beacon).length < 0.6 { returning = nil }
            flight.step(walk(toward: beacon))
        } else {
            flight.step(tour.input(for: flight))
        }
    }
    #expect(flight.won && flight.allSecrets && flight.failures == 0)
    let tick = flight.tick
    flight.step(.init(encore: true))
    #expect(flight.encores == 1 && !flight.won && flight.dawn == 0)
    #expect(flight.dawnTicks == 0)
    #expect(flight.tick == tick + 1 && flight.lit == [.meadow] && flight.canLaunch)
    #expect(flight.goal == .frost && flight.pearlCharge == 0 && !flight.emberBell && !flight.chimeSynced)
    flight.step(.init(reset: true))
    #expect(flight.secrets == [.meadow, .frost, .tide, .ember, .chime])
}
