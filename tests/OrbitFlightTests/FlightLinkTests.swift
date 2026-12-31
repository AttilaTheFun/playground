import Foundation
import ShakerWorld
import Testing

private func replayLink(_ data: Data, cursor: String) -> String {
    let payload = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    return "#take1." + payload + "." + cursor
}

@Test func dawnLinkSharesTheEntireCLIReplayAtTheChosenFrame() throws {
    let take = FlightArchive.demonstration()
    let data = try FlightArchive(take).data()
    let start = take.duration / 2
    let fragment = try FlightLink.fragment(take, start: start)
    #expect(fragment.utf8.count <= 16_384)
    #expect(fragment == replayLink(data, cursor: String(start)))
    let link = try FlightLink.read(fragment)
    let file = try FlightLink.file(data)
    #expect(link.start == start && file.start == 0)
    #expect(link.recording == take && file.recording == take)
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    try world.load(link.recording)
    world.seek(to: link.start)
    #expect(world.tick == start)
    world.seek(to: take.duration)
    #expect(world.state.won)
}

@Test func replayLinkRetainsEditsAndInputsOnBothSidesOfTheCursor() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(tune: .init(property: .walkSpeed, value: 7.25), overtones: 1))
    world.advance(.init(jump: true, boost: 2.625))
    for _ in 0..<100 { world.advance(.init()) }
    let atPress = world.state
    world.advance(.init(jump: true, airImpulse: -3.125))
    world.advance(.init(move: [-0.2, 0.7], turn: 0.375))
    let fragment = try FlightLink.fragment(world.recording, start: atPress.tick)
    let link = try FlightLink.read(fragment)
    #expect(link.recording == world.recording)
    let copy = Expedition(clock: .init(.manual)) { SolarSystem() }
    try copy.load(link.recording)
    copy.seek(to: link.start)
    #expect(copy.state == atPress)
    copy.seek(to: link.recording.duration)
    #expect(copy.state == world.state)
}

@Test func replayLinksRejectEmptyNonstandardOrInvalidInputs() throws {
    let empty = Recording(initial: Flight())
    #expect(throws: FlightLink.Failure.empty) { try FlightLink.fragment(empty, start: 0) }
    #expect(throws: FlightLink.Failure.empty) { try FlightLink.file(FlightArchive(empty).data()) }
    var initial = Flight()
    initial.energy = 0.25
    let event = Timed(FlightInput(), at: 0)
    let snapshot = try Recording(initial: initial, duration: 1, controls: [event])
    #expect(throws: FlightLink.Failure.invalid) { try FlightLink.fragment(snapshot, start: 0) }
    for input in [FlightInput(boost: 21), FlightInput(airImpulse: -13), FlightInput(overtones: 1)] {
        let take = try Recording(initial: Flight(), duration: 2, controls: [event, Timed(input, at: 1)])
        let data = try FlightArchive(take).data()
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.fragment(take, start: 0) }
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.file(data) }
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.read(replayLink(data, cursor: "0")) }
    }
}

@Test func copyingAtTheEndSharesTheWholeFlightFromTheBeginning() throws {
    let take = try Recording(initial: Flight(), duration: 12_000, controls: [Timed(FlightInput(), at: 0)])
    let whole = try FlightLink.read(FlightLink.fragment(take, playhead: take.duration))
    #expect(whole.start == 0 && whole.recording == take)
    let last = try FlightLink.read(FlightLink.fragment(take, playhead: take.duration - 1))
    #expect(last.start == take.duration - 1)
}

@Test func replayShareURLContainsOnlyThePublishedGameAndTheWebReplay() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    world.advance(.init(tune: .init(property: .walkSpeed, value: 7.25)))
    world.advance(.init(jump: true, boost: 2.625))
    for _ in 0..<75 { world.advance(.init()) }
    let airborne = world.state
    world.advance(.init(jump: true, airImpulse: -3.125))
    let take = world.recording
    for cursor in [airborne.tick, take.duration] {
        let url = try FlightLink.shareURL(take, playhead: cursor)
        let fragment = try FlightLink.fragment(take, playhead: cursor)
        #expect(url.absoluteString == "https://attilathefun.github.io/shaker/orbit/" + fragment)
        let payload = try #require(url.fragment)
        let replay = try FlightLink.read("#" + payload)
        #expect(replay.recording == take)
        let copy = Expedition(clock: .init(.manual)) { SolarSystem() }
        try copy.load(replay.recording)
        copy.seek(to: replay.start)
        #expect(copy.state == (cursor == take.duration ? Flight() : airborne))
    }
}

@Test func replayLinkRequiresACompletePayloadAndExactCursor() throws {
    let take = try Recording(initial: Flight(), duration: 2, controls: [Timed(FlightInput(), at: 0)])
    let data = try FlightArchive(take).data()
    let link = try FlightLink.fragment(take, start: 1)
    #expect(try FlightLink.read(link).start == 1)
    for start in [-1, 2, Int.max] {
        #expect(throws: FlightLink.Failure.cursor) { try FlightLink.fragment(take, start: start) }
    }
    for invalid in ["", "#take1.", "#take1..0", "#take1.!!!!.0", "#take1.e30=.0", "#take2." + link,
                    String(link.dropLast(2)), link + ".2", link + " ", link + "0"] {
        #expect(throws: FlightLink.Failure.self) { try FlightLink.read(invalid) }
    }
    for cursor in ["", "-1", "+1", "01", "2", "1.0", "999999999999999999999"] {
        #expect(throws: FlightLink.Failure.cursor) { try FlightLink.read(replayLink(data, cursor: cursor)) }
    }
    var nested = data.dropLast()
    nested.append(Data((",\"ignored\":" + String(repeating: "[", count: 1000)
                      + String(repeating: "]", count: 1000) + "}").utf8))
    for bad in [Data(), data.dropLast(), nested] {
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.file(bad) }
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.read(replayLink(bad, cursor: "0")) }
    }
}

@Test func replaySharingBoundsTheWholeLinkFileAndFlight() throws {
    let event = Timed(FlightInput(), at: 0)
    let limit = try Recording(initial: Flight(), duration: 36_000, controls: [event])
    let finalFrame = try FlightLink.fragment(limit, start: 35_999)
    #expect(try FlightLink.read(finalFrame).start == 35_999)
    let long = try Recording(initial: Flight(), duration: 36_001, controls: [event])
    let data = try FlightArchive(long).data()
    #expect(throws: FlightLink.Failure.duration) { try FlightLink.shareURL(long, playhead: 0) }
    #expect(throws: FlightLink.Failure.duration) { try FlightLink.fragment(long, start: 0) }
    #expect(throws: FlightLink.Failure.duration) { try FlightLink.file(data) }
    #expect(throws: FlightLink.Failure.duration) { try FlightLink.read(replayLink(data, cursor: "0")) }

    // Add legal JSON whitespace to put the cursor exactly at the link boundary.
    var padded = try FlightArchive(limit).data()
    padded.append(Data(repeating: 32, count: 12_279 - padded.count))
    let full = replayLink(padded, cursor: "1234")
    #expect(full.utf8.count == 16_384)
    #expect(try FlightLink.read(full).start == 1234)
    #expect(throws: FlightLink.Failure.linkSize) { try FlightLink.read(full + "5") }
    padded.append(Data(repeating: 32, count: 1_000_000 - padded.count))
    #expect(try FlightLink.file(padded).recording == limit)
    padded.append(32)
    #expect(throws: FlightLink.Failure.fileSize) { try FlightLink.file(padded) }

    for count in [180, 600] {
        let inputs = (0..<count).map { Timed(FlightInput(action: $0.isMultiple(of: 2)), at: $0) }
        let dense = try Recording(initial: Flight(), duration: count, controls: inputs)
        let shared = try FlightLink.fragment(dense, start: count - 1)
        let link = try FlightLink.read(shared)
        #expect(link.start == count - 1 && link.recording == dense)
        #expect(try FlightLink.file(FlightArchive(dense).data()).recording == dense)
    }
}

@Test func packedReplayLinksRetainTheExactAnalogFlightAndOpeningEdits() throws {
    let live = Expedition(clock: .init(.manual)) { SolarSystem() }
    live.advance(.init(tune: .init(property: .walkSpeed, value: 7.25), overtones: 1))
    for i in 1..<800 {
        let x = Float(i) / 1_000
        live.advance(.init(move: [x, 0.5 - x], jump: i == 25 || i == 75, airImpulse: i == 75 ? 2.125 : nil))
    }
    let archive = try FlightArchive(live.recording)
    let plain = try archive.data()
    let packed = try archive.data(preferring: 12_200)
    #expect(plain.count > FlightLink.linkLimit)
    #expect(String(decoding: plain, as: UTF8.self).contains("\"orbit\":1"))
    let text = String(decoding: packed, as: UTF8.self)
    #expect(text.contains("\"orbit\":2") && text.contains("\"count\":800"))
    let fragment = try FlightLink.fragment(live.recording, start: 75)
    #expect(fragment == replayLink(packed, cursor: "75"))
    let copy = Expedition(clock: .init(.manual)) { SolarSystem() }
    let link = try FlightLink.read(fragment)
    try copy.load(link.recording)
    copy.seek(to: link.start)
    #expect(copy.tick == 75)
    copy.seek(to: copy.recording.duration)
    #expect(copy.state == live.state)
    for bad in [
        text.replacingOccurrences(of: "\"orbit\":2", with: "\"orbit\":1"),
        text.replacingOccurrences(of: "\"orbit\":2", with: "\"orbit\":3"),
        text.replacingOccurrences(of: "\"count\":800", with: "\"count\":799"),
        text.replacingOccurrences(of: "\"ticks\":800", with: "\"ticks\":799")
    ] {
        #expect(throws: FlightLink.Failure.invalid) { try FlightLink.file(Data(bad.utf8)) }
    }

    let misplaced = try Recording(initial: Flight(), duration: 2, controls: [
        Timed(FlightInput(), at: 0), Timed(FlightInput(overtones: 1), at: 1)
    ])
    let invalid = try FlightArchive(misplaced).data(preferring: 0)
    #expect(throws: FlightLink.Failure.invalid) { try FlightLink.file(invalid) }
}
