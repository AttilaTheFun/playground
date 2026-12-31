import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

private func previousProfile() throws -> String {
    let world = World(clock: .init(.manual)) { SolarSystem() }
    for _ in 0..<680 {
        let pilot = world.state
        guard let note = pilot.secretLocation(.meadow) else { break }
        let d = note - pilot.position
        let x = dot(d, pilot.right), y = dot(d, pilot.forward)
        let magnitude = max(0.01, (x * x + y * y).squareRoot())
        world.advance(.init(move: [x / magnitude, y / magnitude]))
    }
    try #require(world.state.secrets == [.meadow])
    let data = try FlightArchive(world.recording).data()
    return "1\nMeadow\n" + String(decoding: data, as: UTF8.self)
}

@Test func aPreviousProfileKeepsItsNotesAfterANewGameReplacesTheReplay() throws {
    var log = FlightLog(profile: try previousProfile())
    let original = try #require(log.last)
    #expect(log.unlocked && log.earned == [.meadow])
    let world = World(clock: .init(.manual)) { SolarSystem() }
    log.start(world, guided: false, trials: true)
    #expect(world.state.trialWorld == .meadow && world.state.trialEcho != nil)
    #expect(world.state.lastDiscovery == nil && world.state.secrets == log.earned)
    #expect(world.recording.initial == Flight() && world.recording.controls.first?.value.overtones == 1)
    #expect(!log.capture(world, watching: false) && log.last == original)
    for input in FlightTour.countermelody.dropFirst() {
        world.advance(input)
        _ = log.capture(world, watching: false)
        if world.state.checkpoint == .frost { break }
    }
    #expect(log.location == "Frost" && log.last != original)
    var cold = FlightLog(profile: log.profile)
    #expect(cold.earned == [.meadow] && cold.unlocked)
    let copy = World(clock: .init(.manual)) { SolarSystem() }
    try cold.resume(copy)
    #expect(copy.state == world.state && copy.recording == world.recording)
    copy.seek(to: 0)
    #expect(copy.state.secrets.isEmpty)
    copy.seek(to: 1)
    #expect(copy.state.secrets == [.meadow] && copy.state.trialEcho != nil)
    cold.start(copy, guided: false, trials: false)
    #expect(copy.state.secrets == [.meadow] && copy.state.countermelody == nil)
}

@Test func guidedFlightsKeepOriginalInputsAndEncoreRecallsTheProfile() throws {
    var log = FlightLog(profile: try previousProfile())
    let original = log.last
    for trials in [false, true] {
        let world = World(clock: .init(.manual)) { SolarSystem() }
        log.start(world, guided: true, trials: trials)
        #expect(world.tick == 0)
        for input in trials ? FlightTour.countermelody : FlightTour.inputs {
            world.advance(input)
            _ = log.capture(world, watching: true)
        }
        #expect(world.state.won && world.state.secrets.isEmpty && log.last == original)
        let data = try FlightArchive(world.recording).data()
        #expect(!String(decoding: data, as: UTF8.self).contains("overtones"))
        world.advance(log.opening(trials: !trials, encore: true))
        #expect(world.state.secrets == [.meadow])
        let copied = World(clock: .init(.manual)) { SolarSystem() }
        try copied.load(FlightArchive.read(FlightArchive(world.recording).data()))
        copied.seek(to: world.tick)
        #expect(copied.state == world.state)
    }
}

@Test func dawnSuggestsTheNextUncollectedBeaconInFlightOrder() {
    var flight = Flight()
    flight.won = true
    for (index, id) in [PlanetID.frost, .tide, .ember, .chime].enumerated() {
        let progress = flight.overtoneProgress(including: flight.secrets)
        #expect(progress.count == index)
        #expect(progress.hint.contains("Encore"))
        #expect(progress.hint.contains(String(describing: id).capitalized))
        #expect(progress.hint.contains("pause to listen"))
        flight.secrets.insert(id)
    }
    let last = flight.overtoneProgress(including: [])
    #expect(last.count == 4 && last.hint.contains("Explore"))
    flight.step(.init(listen: true))
    #expect(flight.trail?.planet == .meadow)
}

@Test func watchedDawnOnlyOffersExploreWhenTheClueIsAvailableInThisFlight() {
    var flight = Flight()
    for input in FlightTour.inputs { flight.step(input) }
    #expect(flight.won && !flight.canListen)
    let saved: Set<PlanetID> = [.frost, .tide, .ember, .chime]
    let last = flight.overtoneProgress(including: saved)
    #expect(last.count == 4 && last.hint.contains("Encore") && last.hint.contains("Meadow"))
    let complete = flight.overtoneProgress(including: saved.union([.meadow]))
    #expect(complete.count == 5 && complete.hint.contains("guiding hand"))
    #expect(flight.secrets.isEmpty)
}

@Test func invalidOrMidJourneyOvertoneEventsCannotAddNotes() throws {
    for bad in [UInt8(0), 32, 255] {
        let world = World(clock: .init(.manual)) { SolarSystem() }
        world.advance(.init(overtones: bad))
        #expect(world.state.secrets.isEmpty)
        let badData = try FlightArchive(world.recording).data()
        #expect(throws: RecordingError.incompatible) { try FlightArchive.read(badData) }
    }
    let world = World(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init())
    world.advance(.init(overtones: 31))
    #expect(world.state.secrets.isEmpty)
    let data = try FlightArchive(world.recording).data()
    #expect(throws: RecordingError.incompatible) { try FlightArchive.read(data) }
    #expect(FlightLog(profile: "2\n1\n32\nMeadow\n{}").earned.isEmpty)
    #expect(Flight.notes(in: 31).count == 5 && !Flight.notes(in: 31).contains(.eclipse))
}
