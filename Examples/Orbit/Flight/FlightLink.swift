import Foundation
import ShakerWorld

/// A theater cursor beside a complete .orbit file. Only the inputs travel.
struct FlightLink {
    static let prefix = "#take1."
    static let linkLimit = 16_384
    static let fileLimit = 1_000_000
    static let tickLimit = 5 * 60 * Flight.tickRate

    let recording: Recording<Flight>
    let start: Int

    enum Failure: LocalizedError, Equatable {
        case invalid, empty, cursor, duration, linkSize, fileSize

        var errorDescription: String? {
            switch self {
            case .invalid: "Choose a complete Orbit replay file or copy the original replay link again."
            case .empty: "Record a flight before sharing a replay."
            case .cursor: "Choose a point before the end of the flight."
            case .duration: "Choose a flight up to five minutes long."
            case .linkSize: "This flight is too large for a link. Share the Replay file instead."
            case .fileSize: "Choose a Replay file up to 1 MB."
            }
        }
    }

    private static func check(start: Int, duration: Int) throws {
        guard duration > 0 else { throw Failure.empty }
        guard duration <= tickLimit else { throw Failure.duration }
        guard (0..<duration).contains(start) else { throw Failure.cursor }
    }

    /// Copy at the end follows Play and restarts the entire take.
    static func firstTick(playhead: Int, duration: Int) -> Int {
        playhead == duration ? 0 : playhead
    }

    static func fragment(_ recording: Recording<Flight>, playhead: Int) throws -> String {
        try fragment(recording, start: firstTick(playhead: playhead, duration: recording.duration))
    }

    static func shareURL(_ recording: Recording<Flight>, playhead: Int) throws -> URL {
        let payload = try fragment(recording, playhead: playhead)
        guard let url = URL(string: OrbitDocument.publishedAddress + payload) else { throw Failure.invalid }
        return url
    }

    static func fragment(_ recording: Recording<Flight>, start: Int) throws -> String {
        try check(start: start, duration: recording.duration)
        let suffix = ".\(start)"
        let budget = (linkLimit - prefix.utf8.count - suffix.utf8.count) / 4 * 3
        // Even packed input needs one flag byte per event.
        guard recording.controls.count <= budget else { throw Failure.linkSize }
        guard let archive = try? FlightArchive(recording), (try? archive.recording()) != nil,
              let data = try? archive.data(preferring: budget) else { throw Failure.invalid }
        guard data.count <= budget else { throw Failure.linkSize }
        return prefix + encoded(data) + suffix
    }

    static func read(_ fragment: String) throws -> Self {
        guard fragment.utf8.count <= linkLimit else { throw Failure.linkSize }
        guard fragment.hasPrefix(prefix) else { throw Failure.invalid }
        let parts = fragment.dropFirst(prefix.count).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[1]), String(start) == parts[1] else { throw Failure.cursor }
        let text = parts[0].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: text), encoded(data) == parts[0] else { throw Failure.invalid }
        return try decode(data, start: start)
    }

    static func file(_ data: Data) throws -> Self {
        guard data.count <= fileLimit else { throw Failure.fileSize }
        return try decode(data, start: 0)
    }

    private static func encoded(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private static func decode(_ data: Data, start: Int) throws -> Self {
        // Orbit writes shallow UTF-8 JSON. Bound nesting before invoking the
        // recursive decoder on Wasm, including in fields Codable would ignore.
        var depth = 0, quoted = false, escaped = false
        for byte in data {
            if byte == 0 { throw Failure.invalid }
            if escaped { escaped = false }
            else if quoted && byte == 92 { escaped = true }
            else if byte == 34 { quoted.toggle() }
            else if !quoted {
                if byte == 91 || byte == 123 { depth += 1 }
                if byte == 93 || byte == 125 { depth -= 1 }
                guard (0...8).contains(depth) else { throw Failure.invalid }
            }
        }
        guard let take = try? FlightArchive.read(data) else { throw Failure.invalid }
        try check(start: start, duration: take.duration)
        return Self(recording: take, start: start)
    }
}
