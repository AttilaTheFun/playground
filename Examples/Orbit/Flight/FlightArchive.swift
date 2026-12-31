import Foundation
import ShakerWorld

/// A transport for inputs only. A loaded take always boots a known solar
/// system with its ordinary controller; it can't inject world state or code.
struct FlightArchive: Codable {
    private enum Format: Int, Codable { case plain = 1, packed = 2 }
    static let byteLimit = 16 * 1_024 * 1_024
    static let controlLimit = 72_000
    static let tickLimit = Flight.tickRate * 3_600
    private var orbit: Format
    let tickRate: Int
    let ticks: Int
    let controls: [Timed<FlightInput, Int>]
    /// Only a landing test includes an expectation. A normal replay ignores
    /// this field and always starts from the same initial world.
    let landing: LandingTest.Expectation?

    init(_ recording: Recording<Flight>, landing: LandingTest.Expectation? = nil) throws {
        guard recording.duration <= Self.tickLimit, recording.controls.count <= Self.controlLimit,
              recording.initial == Flight() else { throw RecordingError.incompatible }
        orbit = .plain
        tickRate = recording.rate
        ticks = recording.duration
        controls = recording.controls
        self.landing = landing
    }

    private enum CodingKeys: String, CodingKey { case orbit, tickRate, ticks, controls, landing }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        orbit = try values.decode(Format.self, forKey: .orbit)
        tickRate = try values.decode(Int.self, forKey: .tickRate)
        ticks = try values.decode(Int.self, forKey: .ticks)
        guard tickRate == Flight.tickRate, (0...Self.tickLimit).contains(ticks) else {
            throw RecordingError.incompatible
        }
        switch orbit {
        case .plain:
            controls = try values.decode([Timed<FlightInput, Int>].self, forKey: .controls)
        case .packed:
            controls = try values.decode(PackedControls.self, forKey: .controls).events(ticks: ticks)
        }
        landing = try values.decodeIfPresent(LandingTest.Expectation.self, forKey: .landing)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(orbit, forKey: .orbit)
        try values.encode(tickRate, forKey: .tickRate)
        try values.encode(ticks, forKey: .ticks)
        switch orbit {
        case .plain: try values.encode(controls, forKey: .controls)
        case .packed: try values.encode(PackedControls(controls), forKey: .controls)
        }
        try values.encodeIfPresent(landing, forKey: .landing)
    }

    /// Prefer the original, human-readable file. If a link or checkpoint
    /// needs less space, keep the same ticks and pack just the controls.
    /// Callers decide whether the result fits their transport.
    func data(preferring limit: Int = Self.byteLimit) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let budget = min(Self.byteLimit, max(0, limit))
        // Even one digit per axis and no optional fields requires over
        // 90 bytes per plain input. Avoid materializing
        // megabytes of JSON on a phone when it cannot possibly fit.
        if orbit == .plain, controls.count <= budget / 90 {
            let bytes = try encoder.encode(self)
            if bytes.count <= budget { return bytes }
        }
        var archive = self
        archive.orbit = .packed
        let bytes = try encoder.encode(archive)
        guard bytes.count <= Self.byteLimit else { throw RecordingError.incompatible }
        return bytes
    }

    #if os(Linux) || os(macOS)
    static func read(from url: URL) throws -> Recording<Flight> {
        try readFile(url).recording()
    }

    static func readFile(_ url: URL) throws -> Self {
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
        return try JSONDecoder().decode(Self.self, from: data)
    }
    #endif

    static func read(_ data: Data) throws -> Recording<Flight> {
        guard data.count <= byteLimit else { throw RecordingError.incompatible }
        return try JSONDecoder().decode(Self.self, from: data).recording()
    }

    func recording() throws -> Recording<Flight> {
        guard tickRate == Flight.tickRate,
              (0...Self.tickLimit).contains(ticks), controls.count <= Self.controlLimit,
              controls.allSatisfy({ event in
                  let input = event.value
                  return input == input.sanitized &&
                      (input.overtones == nil || event.time == 0 || input.encore || input.countermelody == true)
              }) else {
            throw RecordingError.incompatible
        }
        return try Recording(initial: Flight(), duration: ticks, controls: controls)
    }

    static func demonstration() -> Recording<Flight> {
        let world = World(clock: .init(.manual)) { SolarSystem() }
        for input in FlightTour.inputs { world.advance(input) }
        return world.recording
    }
}

extension World where Root == SolarSystem {
    /// A restored snapshot can start a new recording partway through a jump.
    /// In that case the earliest available frame is the snapshot itself.
    func seekToLastJump() {
        seek(to: max(0, (state.lastJumpTick ?? 0) - recording.initial.tick))
    }
}
