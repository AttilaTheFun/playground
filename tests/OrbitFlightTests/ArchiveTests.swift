import Foundation
import ShakerWorld
import Testing

@Test func compactOrbitReplayRoundTripsOnlyInputs() throws {
    let take = FlightArchive.demonstration()
    let data = try FlightArchive(take).data()
    #expect(data.count < 12_000)
    #expect(try FlightArchive.read(data) == take)
    let last = take.launch(before: take.duration)
    #expect(take.input(at: last)?.jump == true)
    #expect(take.launch(before: last) < last)
    let malformed = Data("{\"orbit\":1,\"tickRate\":120,\"ticks\":4,\"controls\":[]}".utf8)
    #expect(throws: RecordingError.incompatible) { try FlightArchive.read(malformed) }
}

@Test func archiveRejectsLongOrDenseTakesBeforeSeeking() throws {
    let event = Timed(FlightInput(), at: 0)
    let long = try Recording<Flight>(initial: Flight(), duration: FlightArchive.tickLimit + 1, controls: [event])
    #expect(throws: RecordingError.incompatible) { try FlightArchive(long) }
    let events = (0...FlightArchive.controlLimit).map { Timed(FlightInput(jump: $0.isMultiple(of: 2)), at: $0) }
    let dense = try Recording<Flight>(initial: Flight(), duration: events.count, controls: events)
    #expect(throws: RecordingError.incompatible) { try FlightArchive(dense) }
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
