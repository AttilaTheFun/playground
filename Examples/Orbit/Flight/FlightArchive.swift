import Foundation
import ShakerWorld

/// A transport for inputs only. A loaded take always boots a known solar
/// system with its ordinary controller; it can't inject world state or code.
struct FlightArchive: Codable {
    static let version = 1
    static let byteLimit = 16 * 1_024 * 1_024
    static let controlLimit = 72_000
    static let tickLimit = Flight.tickRate * 3_600
    let orbit: Int
    let tickRate: Int
    let ticks: Int
    let controls: [Timed<FlightInput, Int>]

    init(_ recording: Recording<Flight>) throws {
        guard recording.duration <= Self.tickLimit, recording.controls.count <= Self.controlLimit,
              recording.initial == Flight() else { throw RecordingError.incompatible }
        orbit = Self.version
        tickRate = recording.rate
        ticks = recording.duration
        controls = recording.controls
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.byteLimit else { throw RecordingError.incompatible }
        return bytes
    }

    #if os(Linux) || os(macOS)
    static func read(from url: URL) throws -> Recording<Flight> {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw RecordingError.incompatible
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(65_536, byteLimit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= byteLimit else { throw RecordingError.incompatible }
        }
        return try read(data)
    }
    #endif

    static func read(_ data: Data) throws -> Recording<Flight> {
        guard data.count <= byteLimit else { throw RecordingError.incompatible }
        let file = try JSONDecoder().decode(Self.self, from: data)
        guard file.orbit == version && file.tickRate == Flight.tickRate,
              (0...tickLimit).contains(file.ticks), file.controls.count <= controlLimit,
              file.controls.allSatisfy({ event in
                  let input = event.value
                  return input == input.sanitized &&
                      (input.overtones == nil || event.time == 0 || input.encore || input.countermelody == true)
              }) else {
            throw RecordingError.incompatible
        }
        return try Recording(initial: Flight(), duration: file.ticks, controls: file.controls)
    }

    static func demonstration() -> Recording<Flight> {
        let world = World(clock: .init(.manual)) { SolarSystem() }
        for input in FlightTour.inputs { world.advance(input) }
        return world.recording
    }
}

extension Recording where State == Flight {
    func launch(before end: Int) -> Int {
        var held = false
        var last = 0
        for sample in controls {
            if sample.time >= end { break }
            if sample.value.jump && !held { last = sample.time }
            held = sample.value.jump
        }
        return last
    }
}
