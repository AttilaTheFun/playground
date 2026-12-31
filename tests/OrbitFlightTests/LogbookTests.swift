import Foundation
import ShakerWorld
import Testing

@Test func beaconSurvivesRestartAndReplayCannotReplaceIt() throws {
    let live = World(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.begin(live.state)
    for input in FlightTour.inputs {
        live.advance(input)
        if log.capture(live, watching: false) { break }
    }
    #expect(live.state.checkpoint == .frost)
    let original = live.state
    let bytes = try #require(log.last)
    let look = World(clock: .init(.manual)) { SolarSystem() }
    log.begin(look.state)
    for input in FlightTour.inputs {
        look.advance(input)
        _ = log.capture(look, watching: true)
    }
    #expect(log.last == bytes)
    #expect(log.location == "Frost")
    #expect(log.unlocked)
    var cold = FlightLog(take: log.last, unlocked: log.unlocked, location: log.location)
    try cold.resume(look)
    #expect(look.state == original)
    #expect(look.recording == live.recording)
    look.advance(FlightInput(jump: true))
    #expect(look.tick == live.tick + 1)
    #expect(look.state != original && live.state == original)
}

@Test func damagedLocalReplayLeavesCurrentWorldAlone() {
    let live = World(clock: .init(.manual)) { SolarSystem() }
    live.advance(.init(jump: true))
    let state = live.state
    var broken = FlightLog(take: Data("short take".utf8), unlocked: true, location: "Frost")
    #expect(throws: (any Error).self) { try broken.resume(live) }
    #expect(live.state == state)
    #expect(FlightLog(take: Data(repeating: 0, count: 920_000), unlocked: false, location: "Tide").last == nil)
}

@Test func secondDawnCheckpointContainsTheClearedTrials() throws {
    let world = World(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.begin(world.state)
    var saves = 0
    for input in FlightTour.countermelody {
        world.advance(input)
        if log.capture(world, watching: false) { saves += 1 }
    }
    #expect(saves >= 6 && saves < 20)
    try log.resume(world)
    #expect(world.state.won && world.state.dawn == 1)
    #expect(world.state.countermelody?.cleared.count == 6)
}
