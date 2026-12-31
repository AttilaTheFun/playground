import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

private func followSpark(in flight: Flight, toward point: Vector3) -> FlightInput {
    let d = point - flight.position
    let angle = atan2(dot(d, flight.forward), dot(d, flight.right))
    let snapped = (angle * 8 / (2 * .pi)).rounded() * 2 * .pi / 8
    return FlightInput(move: [cos(snapped), sin(snapped)])
}

/// Choose Listen, or walk up to the visible pink sparks. Both players
/// follow the arrows with an eight-way stick updated twenty times a second.
@Test func bringFiveHiddenOvertonesHomeAndSeeTheGloveOnTheNextTrip() throws {
    for explicit in [true, false] {
        let world = World(clock: .init(.manual)) { SolarSystem() }
        var guide = FlightTour()
        var joined: Set<PlanetID> = []
        var found: [PlanetID] = []
        var sample = FlightInput()
        var tick = 0
        var nextSpark = 1
        for _ in 0..<12_000 where !world.state.won {
            let f = world.state
            if let leg = f.trail {
                if joined.insert(leg.planet).inserted { tick = 0 }
                if f.secrets.contains(leg.planet) && found.last != leg.planet { found.append(leg.planet) }
                if tick.isMultiple(of: 6) { sample = followSpark(in: f, toward: f.objectiveTarget) }
                tick += 1
                world.advance(sample)
            } else if let id = f.clueWorld {
                if explicit || id == .meadow {
                    if id == .meadow { #expect(f.secrets.count == 4 && f.goal == .meadow) }
                    world.advance(.init(listen: true))
                } else {
                    if tick.isMultiple(of: 6) {
                        let body = f.planet(id)
                        let path = OvertoneTrail.path(id)
                        func position(_ index: Int) -> Vector3 {
                            body.center + body.rotation.rotate(path[index]) * (body.radius + 0.72)
                        }
                        if (position(nextSpark) - f.position - f.normal * 0.72).length < 0.82 {
                            nextSpark = min(path.count - 1, nextSpark + 1)
                        }
                        sample = followSpark(in: f, toward: position(nextSpark))
                    }
                    tick += 1
                    world.advance(sample)
                }
            } else {
                nextSpark = 1
                tick = 0
                world.advance(guide.input(for: f))
            }
        }
        #expect(found == [.frost, .tide, .ember, .chime, .meadow])
        #expect(world.state.won && world.state.allSecrets && world.state.failures == 0)
        #expect(world.state.trail == nil && joined == world.state.secrets)
        world.advance(.init(countermelody: true))
        #expect(world.state.trialWorld == .meadow && world.state.trialEcho != nil)
        let bytes = try FlightArchive(world.recording).data()
        let replay = World(clock: .init(.manual)) { SolarSystem() }
        try replay.load(FlightArchive.read(bytes))
        replay.seek(to: world.tick)
        #expect(replay.state == world.state)
    }
}

@Test func listeningIsOptionalAndTheMeadowClueWaitsForTheOtherFour() {
    var flight = Flight()
    #expect(!flight.canListen)
    flight.step(.init(listen: true))
    #expect(flight.canLaunch && flight.trail == nil)
    flight = Flight()
    for input in FlightTour.inputs where flight.checkpoint == .meadow { flight.step(input) }
    #expect(flight.canListen && flight.canLaunch)
    flight.step(.init(listen: true))
    #expect(flight.trail?.planet == .frost && flight.objective == .overtone)
    flight.step(.init(listen: false))
    #expect(flight.canLaunch && flight.trail == nil)
    flight.step(.init(listen: true))
    flight.step(.init(reset: true))
    #expect(flight.canLaunch && flight.trail == nil)
    var home = Flight()
    for input in FlightTour.inputs { home.step(input) }
    #expect(home.won && !home.canListen && home.secrets.isEmpty)
}
