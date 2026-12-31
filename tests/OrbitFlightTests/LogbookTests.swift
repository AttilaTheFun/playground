import Foundation
import ShakerWorld
import Testing

@MainActor @Test func orbitCopiesKeepIndependentCheckpointsAndTheOriginalContinue() throws {
    let suite = "OrbitTests-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let installed = "1:12:20:1"
    let copy = "1:13:20:1"
    let replacement = "1:13:20:2" // Same device and inode, new birth time.
    let key = "orbit-lost-chord-log-v1"
    let world = World(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(jump: true))
    let earlier = world.recording
    let bytes = try FlightArchive(earlier).data()
    let previous = "1\nMeadow\n" + String(decoding: bytes, as: UTF8.self)
    defaults.set(previous, forKey: key)

    let book = Logbook(directory: copy, builtIn: installed, defaults: defaults)
    var log = book.load()
    #expect(log.last == nil && !log.unlocked)
    log.start(world, guided: false, trials: false)
    for input in FlightTour.inputs {
        world.advance(input)
        if log.capture(world, watching: false, save: { book.save($0) }) { break }
    }
    try #require(log.location == "Frost")
    let newer = world.recording
    #expect(defaults.string(forKey: key) == previous)
    #expect(Logbook(directory: replacement, builtIn: installed, defaults: defaults).load().last == nil)
    var original = Logbook(directory: installed, builtIn: installed, defaults: defaults).load()
    #expect(original.unlocked && original.last == bytes)
    try original.resume(world)
    #expect(world.recording == earlier)
    var reopened = Logbook(directory: copy, builtIn: nil, defaults: defaults).load()
    try reopened.resume(world)
    #expect(world.recording == newer)
    #expect(Logbook(defaults: defaults).load().last == bytes)
}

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

@Test func retryWritesTheFailedBeaconOnceEvenAfterFlyingFarther() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.start(world, guided: false, trials: false)
    var writes = 0
    var stored = ""
    func save(_ candidate: FlightLog) -> Bool {
        writes += 1
        if writes == 2 { return false }
        stored = candidate.profile
        return true
    }
    for input in FlightTour.inputs {
        world.advance(input)
        _ = log.capture(world, watching: false, save: save)
        if world.state.checkpoint == .tide { break }
    }
    try #require(world.state.checkpoint == .tide && writes == 2)
    #expect(log.saveIssue == .storage)
    #expect(log.location == "Frost" && log.profile == stored)
    let missed = world.recording
    for _ in 0..<120 {
        world.advance(.init())
        _ = log.capture(world, watching: false, save: save)
    }
    #expect(writes == 2)
    log.retry(save: save)
    log.retry(save: save)
    #expect(writes == 3 && log.saveIssue == nil && log.location == "Tide")
    var cold = FlightLog(profile: stored)
    try cold.resume(world)
    #expect(world.recording == missed)
}

@Test func aLaterSaveOrANewFlightRetiresAnUnwrittenCheckpoint() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for restart in [false, true] {
        var log = FlightLog()
        log.start(world, guided: false, trials: false)
        for input in FlightTour.inputs {
            world.advance(input)
            guard log.capture(world, watching: false, save: { $0.location != "Frost" }) else { continue }
            if world.state.checkpoint == .frost {
                try #require(log.saveIssue == .storage && log.last == nil && log.location.isEmpty)
                if restart {
                    log.start(world, guided: true, trials: false)
                    break
                }
            }
            if world.state.checkpoint == .tide { break }
        }
        #expect(log.saveIssue == nil)
        #expect(log.location == (restart ? "" : "Tide"))
        log.retry { _ in Issue.record("An old retry replaced a newer flight"); return true }
    }
}

@Test func oversizedFlightWarnsWithoutWritingTheOldBeaconAgain() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.start(world, guided: false, trials: false)
    for input in FlightTour.inputs {
        world.advance(input)
        if log.last == nil { _ = log.capture(world, watching: false) }
        if world.state.checkpoint == .tide { break }
    }
    try #require(world.state.checkpoint == .tide && log.location == "Frost")
    let saved = try #require(log.last)
    // A device change every tick also exceeds the compact representation.
    for tick in 0..<10_000 {
        world.advance(.init(tool: tick.isMultiple(of: 2) ? .anchor : .repel))
    }
    let changed = log.capture(world, watching: false) { _ in
        Issue.record("A stale checkpoint was written again")
        return false
    }
    #expect(changed)
    #expect(log.saveIssue == .tooLarge)
    #expect(log.location == "Frost" && log.last == saved)
    log.retry { _ in Issue.record("An oversized flight cannot be retried"); return false }
}
