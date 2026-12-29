import Foundation
import ShakerScene

/// Values understood by the standalone player. No source, drafts, previous
/// scene generations, file references or executable actions cross this boundary.
public struct Presentation: Codable, Sendable {
    public enum Framing: String, Codable, Sendable, CaseIterable {
        case fit, landscape, portrait

        public var aspect: Double? {
            switch self {
            case .fit: nil
            case .landscape: 16.0 / 9
            case .portrait: 9.0 / 16
            }
        }

        public var label: String {
            switch self {
            case .fit: "Fit"
            case .landscape: "16∶9"
            case .portrait: "9∶16"
            }
        }
    }

    public enum Tap: String, Codable, Sendable, CaseIterable {
        case play, focus, reset
    }

    public let document: Document
    public var framing: Framing
    public var tap: Tap
    public var sound: Bool

    public init(_ document: Document, framing: Framing = .fit, tap: Tap = .play, sound: Bool = false) {
        self.document = Document(document.scene, animation: document.animation)
        self.framing = framing
        self.tap = tap
        self.sound = sound
    }

    public func encoded() throws -> Data {
        try document.preflight()
        guard document.sources.isEmpty, document.drafts == nil, document.generatedScene == nil
        else { throw SceneError.invalidDocument }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= 64 * 1024 * 1024 else { throw SceneError.budgetExceeded }
        return data
    }

    /// Append a scene to the trusted, single-disk, comment-free ZIP built
    /// alongside this version of Shaker. No extraction or filesystem writes.
    public func website(player: Data) throws -> Data {
        let scene = try encoded()
        guard player.count >= 22, player.count <= 96 * 1024 * 1024 else { throw SceneError.invalidDocument }
        let end = player.count - 22
        func value(_ offset: Int, _ size: Int) -> Int {
            var result = 0
            for i in 0..<size { result |= Int(player[player.startIndex + offset + i]) << (8 * i) }
            return result
        }
        let count = value(end + 10, 2)
        let directory = value(end + 16, 4)
        guard value(0, 4) == 0x04034b50, value(end, 4) == 0x06054b50,
            value(end + 4, 4) == 0, count > 0, count < 65535, value(end + 8, 2) == count,
            value(end + 20, 2) == 0, directory > 0, directory <= end - 46,
            value(end + 12, 4) == end - directory, value(directory, 4) == 0x02014b50
        else { throw SceneError.invalidDocument }

        let name = Data("scene.json".utf8)
        let crc = Self.checksum(scene)
        var output = Data(player.prefix(directory))
        func little(_ number: UInt32, bytes: Int = 4) {
            for i in 0..<bytes { output.append(UInt8(truncatingIfNeeded: number >> (8 * i))) }
        }
        func short(_ number: Int) { little(UInt32(number), bytes: 2) }
        func metadata() {
            short(20)
            short(0)
            short(0) // stored
            short(0)
            short(33) // 1980-01-01
            little(crc)
            little(UInt32(scene.count))
            little(UInt32(scene.count))
            short(name.count)
            short(0)
        }
        little(0x04034b50)
        metadata()
        output.append(name)
        output.append(scene)
        let start = output.count
        output.append(player.dropFirst(directory).prefix(end - directory))
        little(0x02014b50)
        short(20)
        metadata()
        short(0)
        short(0)
        short(0)
        little(0)
        little(UInt32(directory))
        output.append(name)
        let length = output.count - start
        little(0x06054b50)
        little(0)
        short(count + 1)
        short(count + 1)
        little(UInt32(length))
        little(UInt32(start))
        short(0)
        return output
    }

    private static func checksum(_ data: Data) -> UInt32 {
        let table = (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 { c = (c >> 1) ^ (c & 1 == 1 ? 0xedb88320 : 0) }
            return c
        }
        var c = UInt32.max
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 255)] ^ (c >> 8) }
        return ~c
    }
}
