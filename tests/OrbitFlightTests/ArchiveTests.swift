import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

@Test func compactOrbitReplayRoundTripsOnlyInputs() throws {
    let take = FlightArchive.demonstration()
    let data = try FlightArchive(take).data()
    #expect(data.count < 12_000)
    #expect(try FlightArchive.read(data) == take)
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    try world.load(take)
    world.seek(to: take.duration)
    world.seekToLastJump()
    let last = world.tick
    #expect(take.input(at: last)?.jump == true)
    world.seekToLastJump()
    #expect(world.tick < last && take.input(at: world.tick)?.jump == true)
    let malformed = Data("{\"orbit\":1,\"tickRate\":120,\"ticks\":4,\"controls\":[]}".utf8)
    #expect(throws: RecordingError.incompatible) { try FlightArchive.read(malformed) }
}

@Test func compactDirectorFramesTheTravelerAboveTheSharedReplayControls() {
    let f = Flight()
    let traveler = Pilot.mesh(PilotPose()).data
    let director = TheaterRig(directed: true)
    for (w, h) in [(390, 844), (320, 568), (358, 329)] {
        let aspect = Float(w) / Float(h)
        let shot = director.camera(f, aspect: aspect)
        #expect(dot(shot.eye - f.position, f.forward) > 0)
        // TheaterPanel reserves one button row above and a row plus the timeline below.
        let inset = h > w ? 47 : 16
        let clear = Float(inset + 42)...Float(h - inset - 150)
        let scale = 2 * tan(shot.verticalFOV * 0.5)
        let visible = stride(from: 0, to: traveler.count, by: 3).allSatisfy { i in
            let p = traveler[i]
            let ray = f.position - shot.eye + f.right * p.x + f.up * p.y - f.forward * p.z
            let span = dot(ray, shot.forward) * scale
            let y = Float(h) * (0.5 - dot(ray, shot.vertical) / span)
            return clear.contains(y) && abs(dot(ray, shot.right)) < 0.5 * span * aspect
        }
        #expect(visible, "Traveler clipped at \(w)×\(h)")
    }
}

@Test func compactDirectorRecoversTheSweepOnSeekAndFollowsTheFirstTourJump() {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for input in FlightTour.inputs {
        world.advance(input)
        if world.state.ground == nil { break }
    }
    let launch = world.tick
    let director = TheaterRig(directed: true)
    for aspect: Float in [390 / 844, 320 / 568, 358 / 329] {
        world.seek(to: launch / 2)
        let sweep = director.camera(world.state, aspect: aspect)
        world.seek(to: launch)
        #expect(director.camera(world.state, aspect: aspect) == TheaterRig().camera(world.state, aspect: aspect))
        world.seek(to: launch / 2)
        #expect(director.camera(world.state, aspect: aspect) == sweep)
    }
}

@Test func archiveRejectsLongOrDenseTakesBeforeSeeking() throws {
    let event = Timed(FlightInput(), at: 0)
    let long = try Recording<Flight>(initial: Flight(), duration: FlightArchive.tickLimit + 1, controls: [event])
    #expect(throws: RecordingError.incompatible) { try FlightArchive(long) }
    let events = (0...FlightArchive.controlLimit).map { Timed(FlightInput(jump: $0.isMultiple(of: 2)), at: $0) }
    let dense = try Recording<Flight>(initial: Flight(), duration: events.count, controls: events)
    #expect(throws: RecordingError.incompatible) { try FlightArchive(dense) }
}

@Test func rewindToTheCeilingPreservesTheChoiceToDrop() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for input in FlightTour.inputs {
        if world.state.inverted && input.jump { break }
        world.advance(input)
    }
    let ceiling = world.state
    try #require(ceiling.inverted && ceiling.objective == .drop)
    world.advance(.init(jump: true))
    world.advance(.init())
    #expect(!world.state.inverted)
    world.seekToLastJump()
    #expect(world.state == ceiling)
    // The device can also drop the pilot. That is not a second jump.
    world.advance(.init(action: true))
    #expect(!world.state.inverted)
    world.seekToLastJump()
    #expect(world.state.ground == .tide && world.state.canLaunch)
}

@Test func lastJumpUsesTheStartOfTheCurrentRecording() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    for _ in 0..<300 { world.advance(.init()) }
    world.restore(world.state)
    for _ in 0..<23 { world.advance(.init()) }
    let pad = world.state
    world.advance(.init(jump: true))
    for _ in 0..<80 { world.advance(.init()) }
    let midair = world.state
    try #require(midair.ground == nil)
    world.seekToLastJump()
    #expect(world.tick == 23 && world.state == pad)
    world.restore(midair)
    for _ in 0..<30 { world.advance(.init()) }
    world.seekToLastJump()
    #expect(world.tick == 0 && world.state == midair)
}

#if os(Linux) || os(macOS)
@Test func archiveReadsBoundedBytesFromDisk() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let take = FlightArchive.demonstration()
    try FlightArchive(take).data().write(to: url, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(try FlightArchive.read(from: url) == take)
    let file = try FileHandle(forWritingTo: url)
    try file.truncate(atOffset: UInt64(FlightArchive.byteLimit + 1))
    try file.close()
    #expect(throws: RecordingError.incompatible) { try FlightArchive.read(from: url) }
}
#endif
