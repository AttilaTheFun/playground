import Foundation

/// A single value that the inspector, a command or a plug-in can supply.
/// Values travel as text so that a Swift integer is never rounded by JSON.
public struct ToolSetting: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case bool, integer, number, text }

    public enum Failure: LocalizedError, Equatable, Sendable {
        case invalidField, invalidValue, unknownField, duplicate, oversized
        public var errorDescription: String? {
            switch self {
            case .invalidField: "Use a named, editable number, integer, Boolean or text value."
            case .invalidValue: "Check the type and range of each tool setting."
            case .unknownField: "This tool does not have the selected setting."
            case .duplicate: "A tool cannot declare the same setting twice."
            case .oversized: "Use at most 32 tool settings and 16 KiB of values."
            }
        }
    }

    public var id: String { name }
    public let name: String
    public let label: String
    public let kind: Kind
    public let defaultValue: String
    public let minimum: Double?
    public let maximum: Double?

    public init(name: String, label: String? = nil, kind: Kind, defaultValue: String,
                minimum: Double? = nil, maximum: Double? = nil) throws {
        guard (1...128).contains(name.utf8.count), name != "_",
              name.first?.isNumber == false,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
            throw Failure.invalidField
        }
        let title = label ?? Self.title(name)
        guard (1...180).contains(title.utf8.count), title.contains(where: { !$0.isWhitespace }),
              Self.singleLine(title) else { throw Failure.invalidField }
        if let minimum, let maximum {
            guard kind == .number || kind == .integer, minimum.isFinite, maximum.isFinite,
                  minimum <= maximum, (maximum - minimum).isFinite,
                  kind != .integer || (minimum.rounded(.up) <= maximum.rounded(.down)) else {
                throw Failure.invalidField
            }
        } else if minimum != nil || maximum != nil {
            throw Failure.invalidField
        }
        self.name = name
        self.label = title
        self.kind = kind
        self.defaultValue = defaultValue
        self.minimum = minimum
        self.maximum = maximum
        guard accepts(defaultValue) else { throw Failure.invalidValue }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(name: c.decode(String.self, forKey: .name),
                      label: c.decode(String.self, forKey: .label),
                      kind: c.decode(Kind.self, forKey: .kind),
                      defaultValue: c.decode(String.self, forKey: .defaultValue),
                      minimum: c.decodeIfPresent(Double.self, forKey: .minimum),
                      maximum: c.decodeIfPresent(Double.self, forKey: .maximum))
    }

    /// No implicit clamping or coercion. Hosts can display a partial draft,
    /// but it must be valid before it can be submitted for processing.
    public func accepts(_ value: String) -> Bool {
        guard value.utf8.count <= 4_096 else { return false }
        switch kind {
        case .bool: return value == "true" || value == "false"
        case .text: return Self.singleLine(value)
        case .integer:
            guard Int64(value) != nil || UInt64(value) != nil else { return false }
        case .number: break
        }
        guard let number = Double(value), number.isFinite else { return false }
        guard let minimum, let maximum else { return true }
        return number >= minimum && number <= maximum
    }

    /// Missing entries keep their current value. Unknown entries are errors.
    public static func check(_ fields: [Self], values: [String: String] = [:]) throws {
        guard fields.count <= 32, values.count <= 32 else { throw Failure.oversized }
        var seen = Set<String>()
        var size = 0
        for field in fields {
            guard seen.insert(field.name).inserted else { throw Failure.duplicate }
            let value = values[field.name] ?? field.defaultValue
            guard field.accepts(value) else { throw Failure.invalidValue }
            size += value.utf8.count
        }
        guard size <= 16_384 else { throw Failure.oversized }
        guard values.keys.allSatisfy(seen.contains) else { throw Failure.unknownField }
    }

    private static func singleLine(_ value: String) -> Bool {
        !value.unicodeScalars.contains {
            $0.properties.generalCategory == .control ||
                $0.properties.generalCategory == .lineSeparator ||
                $0.properties.generalCategory == .paragraphSeparator ||
                $0.properties.isBidiControl
        }
    }

    private static func title(_ name: String) -> String {
        var result = ""
        for letter in name {
            if letter == "_" { result += " " }
            else {
                if letter.isUppercase && result.last?.isLowercase == true { result += " " }
                result += result.isEmpty ? letter.uppercased() : String(letter)
            }
        }
        return result
    }
}
