import Foundation

/// One value crosses the WebAssembly boundary. A little-endian header
/// length and bounded JSON header precede the raw bytes. The same checks
/// run on both sides, independently of the interpreter.
public struct ToolMessage: Sendable {
    public enum Failure: Error, Sendable { case malformed, tooLarge, wrongTool, wrongGeneration }
    public enum Action: String, Codable, Sendable { case inspect, settings, process, result }

    private struct Header: Codable, Sendable {
        let version: Int
        let action: Action
        let generation: String
        let id: String
        let type: String
        let values: [String: String]
        let fields: [ToolSetting]
        let length: Int
    }

    public static let valueLimit = 4_194_304
    private static let headerLimit = 65_536
    public static let limit = 4 + headerLimit + valueLimit

    private let header: Header
    public let payload: Data

    public var action: Action { header.action }
    public var id: String { header.id }
    public var type: String { header.type }
    public var values: [String: String] { header.values }
    public var fields: [ToolSetting] { header.fields }

    public init(action: Action, id: String, type: String,
                values: [String: String] = [:], payload: Data = Data()) throws {
        guard action == .inspect || action == .process else { throw Failure.malformed }
        try self.init(action: action, generation: UUID().uuidString, id: id, type: type,
                      values: values, fields: [], payload: payload)
    }

    private init(action: Action, generation: String, id: String, type: String,
                 values: [String: String], fields: [ToolSetting], payload: Data) throws {
        header = Header(version: 1, action: action, generation: generation, id: id, type: type,
                        values: values, fields: fields, length: payload.count)
        self.payload = payload
        try validate()
    }

    public func reply(fields: [ToolSetting]) throws -> Self {
        guard action == .inspect else { throw Failure.malformed }
        return try Self(action: .settings, generation: header.generation, id: id, type: type,
                        values: [:], fields: fields, payload: Data())
    }

    public func reply(payload: Data) throws -> Self {
        guard action == .process else { throw Failure.malformed }
        return try Self(action: .result, generation: header.generation, id: id, type: type,
                        values: [:], fields: [], payload: payload)
    }

    public func response(_ data: Data) throws -> Self {
        let reply = try Self(data: data)
        guard header.generation == reply.header.generation else { throw Failure.wrongGeneration }
        guard id == reply.id, type == reply.type else { throw Failure.wrongTool }
        switch (action, reply.action) {
        case (.inspect, .settings), (.process, .result): return reply
        default: throw Failure.malformed
        }
    }

    public func encoded() throws -> Data {
        let bytes = try JSONEncoder().encode(header)
        guard bytes.count <= Self.headerLimit else { throw Failure.tooLarge }
        var data = withUnsafeBytes(of: UInt32(bytes.count).littleEndian) { Data($0) }
        data.append(bytes)
        data.append(payload)
        return data
    }

    public init(data: Data) throws {
        guard (5...Self.limit).contains(data.count) else { throw Failure.malformed }
        let length = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard length <= Self.headerLimit, Int(length) <= data.count - 4,
              let metadata = try? JSONDecoder().decode(Header.self, from: data.dropFirst(4).prefix(Int(length))) else {
            throw Failure.malformed
        }
        header = metadata
        payload = Data(data.dropFirst(4 + Int(length)))
        try validate()
    }

    private func validate() throws {
        guard header.version == 1, UUID(uuidString: header.generation) != nil,
              id.utf8.count <= 361, id.contains("."), !id.contains(".."), !id.hasPrefix("."), !id.hasSuffix("."),
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }),
              ["RGBImage", "PCMBuffer", "String"].contains(type),
              header.length == payload.count else { throw Failure.malformed }
        guard payload.count <= Self.valueLimit, values.count <= 32 else { throw Failure.tooLarge }
        guard action == .process || values.isEmpty,
              action == .settings || fields.isEmpty,
              action == .result || action == .process || payload.isEmpty else { throw Failure.malformed }
        try ToolSetting.check(fields)
        for (name, value) in values {
            guard !name.isEmpty, name.utf8.count <= 128, value.utf8.count <= 4_096 else { throw Failure.tooLarge }
        }
    }
}
