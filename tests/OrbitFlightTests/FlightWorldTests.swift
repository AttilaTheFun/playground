import Foundation
import ShakerWorld
import Testing

@Test func rewindARealOvershootAndReleaseTheStickToLandOnFrost() throws {
    let world = World(clock: SimulationClock(.manual)) { SolarSystem() }
    let right = FlightInput(move: [1, 0])
    // Presentation timestamps cannot move a manually clocked test.
    #expect(world.advance(at: 100, input: { right }) == 0)
    world.advance(.init(jump: true))
    for _ in 1..<96 { world.advance(right) }
    let snapshot = try JSONEncoder().encode(world.state)
    for _ in 96..<600 where world.state.ground == nil { world.advance(right) }
    let miss = world.state
    #expect(miss.ground == .tide && miss.objective == .recover)
    #expect(miss.goal == .frost && miss.checkpoint == .meadow)
    #expect(world.recording.controls.count == 2)
    let take = try JSONEncoder().encode(world.recording)

    // Repeat just the failed landing from a midair snapshot.
    let fromSnapshot = World(clock: .init(.manual)) { SolarSystem() }
    fromSnapshot.restore(try JSONDecoder().decode(Flight.self, from: snapshot))
    #expect(fromSnapshot.state.tick == 96 && fromSnapshot.tick == 0)
    for _ in 96..<miss.tick { fromSnapshot.advance(right) }
    #expect(fromSnapshot.state == miss)

    // Load the complete take, seek across an internal checkpoint and
    // branch by letting go of the stick while gravity can still catch us.
    let replay = World(clock: .init(.manual)) { SolarSystem() }
    try replay.load(JSONDecoder().decode(Recording<Flight>.self, from: take))
    replay.seek(to: miss.tick)
    #expect(replay.state == miss)
    replay.seek(to: 96)
    #expect(replay.state == fromSnapshot.recording.initial)
    for _ in 96..<600 where replay.state.ground == nil { replay.advance(.init()) }
    let landed = replay.state
    #expect(landed.ground == .frost && landed.objective == .beacon)
    #expect(replay.recording.duration < miss.tick && replay.recording.controls.last?.time == 96)
    replay.seek(to: 0)
    replay.seek(to: landed.tick)
    #expect(replay.state == landed)
    #expect(world.state == miss && world.recording.duration == miss.tick)
    world.advance(.init(reset: true))
    #expect(world.state.ground == .meadow && world.state.canLaunch)
}

@Test func displayRateAndASecondViewportDoNotChangeTheRecordedFlight() throws {
    let reference = World(clock: .init(.manual)) { SolarSystem() }
    var captures: [Flight] = []
    let ticks: Set<Int> = [217, 480, 1271, 2142, 2217, 2556, 3681, 3898, 4368, 4685, 5305]
    for input in FlightTour.inputs {
        reference.advance(input)
        if ticks.contains(reference.tick) { captures.append(reference.state) }
    }
    let recording = try JSONDecoder().decode(Recording<Flight>.self,
                                             from: JSONEncoder().encode(reference.recording))
    #expect(recording.duration == 5305 && captures.count == ticks.count)
    for fps in [15, 30, 60, 90, 120, 144] {
        let world = World(clock: .init(.live)) { SolarSystem() }
        var replay: [Flight] = []
        var extra = 0
        let seconds = Double(recording.duration) / Double(Flight.tickRate)
        for frame in 0...Int((seconds * Double(fps)).rounded(.up)) {
            let instant = min(seconds, Double(frame) / Double(fps))
            world.advance(at: instant, didAdvance: {
                if ticks.contains($0.tick) { replay.append($0) }
            }, input: { recording.input(at: world.tick) ?? .init() })
            extra += world.advance(at: instant, input: { FlightInput(reset: true) })
        }
        #expect(world.tick == recording.duration && extra == 0, "display rate \(fps)")
        #expect(world.state == reference.state && replay == captures, "display rate \(fps)")
        #expect(world.recording == recording, "display rate \(fps)")
    }
}
