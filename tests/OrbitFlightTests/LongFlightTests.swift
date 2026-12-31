import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

@Test func aLongAnalogFlightContinuesAtTideAndCanStillBranch() throws {
    let live = Expedition(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.start(live, guided: false, trials: false)
    for input in FlightTour.inputs {
        live.advance(input)
        _ = log.capture(live, watching: false)
        if live.state.objective == .pearl { break }
    }
    try #require(live.state.objective == .pearl && log.location == "Frost")

    // Walk laps around Tide before pulling the pearl. Both sticks change at
    // 60 Hz and each sample spans two ticks, as on a phone display.
    var branch = live.state
    var held = FlightInput()
    for frame in 0..<12_100 {
        let f = live.state
        let t = Float(frame) / 60
        let delta = f.destination + Vector3(3 * cos(t), 0, 2 * sin(t)) - f.position
        let stick = SIMD2(dot(delta, f.right), dot(delta, f.forward)) / max(4, delta.length)
        held = FlightInput(move: stick, turn: 0.3 * sin(t * 0.7))
        live.advance(held)
        branch = live.state
        live.advance(held)
        _ = log.capture(live, watching: false)
    }
    try #require(live.recording.controls.count > 12_000 && live.state.checkpoint == .frost)
    var pilot = FlightTour()
    for _ in 0..<600 where live.state.checkpoint != .tide {
        live.advance(pilot.input(for: live.state))
        _ = log.capture(live, watching: false)
    }
    try #require(live.state.checkpoint == .tide)
    try #require(log.location == "Tide")
    let saved = log.profile

    // A tour can pass a later beacon without replacing Continue.
    let tour = Expedition(clock: .init(.manual)) { SolarSystem() }
    log.start(tour, guided: true, trials: false)
    for input in FlightTour.inputs {
        tour.advance(input)
        _ = log.capture(tour, watching: true)
        if tour.state.checkpoint == .ember { break }
    }
    #expect(tour.state.checkpoint == .ember)
    #expect(log.profile == saved)

    var cold = FlightLog(profile: log.profile)
    let copy = Expedition(clock: .init(.manual)) { SolarSystem() }
    try cold.resume(copy)
    #expect(copy.state == live.state)
    #expect(copy.recording == live.recording)
    #expect(copy.recording.input(at: branch.tick - 1) == held)
    #expect(copy.recording.input(at: branch.tick) == held)

    // Scrubbing back to the previous checkpoint must leave Continue intact.
    copy.seek(to: branch.tick)
    #expect(copy.state == branch)
    let replaced = cold.capture(copy, watching: false)
    #expect(!replaced)
    #expect(cold.profile == saved)
    copy.advance(.init(reset: true))
    #expect(copy.state.ground == .frost && copy.recording.duration == branch.tick + 1)

    // Undo the branch at the second tick of a held input. Replaying the
    // original tail must merge that input back into its original run.
    copy.seek(to: branch.tick)
    #expect(copy.state == branch)
    for tick in branch.tick..<live.tick {
        copy.advance(try #require(live.recording.input(at: tick)))
    }
    #expect(copy.recording == live.recording)
    #expect(copy.state == live.state)

    // Continue the restored flight all the way through the next puzzle.
    for _ in 0..<3_000 where copy.state.checkpoint != .ember {
        copy.advance(pilot.input(for: copy.state))
    }
    try #require(copy.state.checkpoint == .ember)
    let wrote = cold.capture(copy, watching: false)
    try #require(wrote && cold.location == "Ember")
    var next = FlightLog(profile: cold.profile)
    try next.resume(tour)
    #expect(tour.state == copy.state)
    #expect(tour.recording == copy.recording)
}
