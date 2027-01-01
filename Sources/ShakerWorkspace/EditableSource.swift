import Foundation

/// A snapshot of one product's Swift files, including any live buffers supplied by the host.
/// Indexing and rewriting use UTF-8 spans. Neither operation evaluates the source.
public struct EditableSource: Equatable, Sendable {
    public enum Kind: Sendable { case number, integer, boolean, string }

    public struct Field: Identifiable, Equatable, Sendable {
        public var id: String { name }
        public let name: String
        /// Optional inspector text. Grants and rewrites always address the property name.
        public let label: String?
        public let type: String
        public let kind: Kind
        public let range: ClosedRange<Double>?
        /// Values are shown without Swift quotes or escapes.
        public let defaultValue: String
        public internal(set) var overrideValue: String?
        public var value: String { overrideValue ?? defaultValue }
        let literal: Range<Int>
    }

    public struct Site: Identifiable, Equatable, Sendable {
        /// Stable across changes to literal values and unrelated line insertions.
        public let id: String
        public let path: String
        /// One-based line and UTF-8 column of the #Editor marker.
        public let line: Int
        public let column: Int
        public let name: String
        public let editorType: String?
        public let modelType: String
        public internal(set) var modelPath: String?
        public internal(set) var fields: [Field] = []
        public internal(set) var conformances = Set<String>()
        let arguments: [Argument]
        var propertyNames: [String] = []
        let parentheses: Range<Int>
    }

    public enum Edit: Sendable, Equatable {
        case setOverride(String)
        case removeOverride
        case setDefault(String)
    }

    public struct Change: Sendable, Equatable {
        public let path: String
        public let source: String
        /// The original revision to pass to the host's compare-and-replace operation.
        public let revision: String?
    }

    public enum Failure: LocalizedError, Equatable {
        case stale, unsupported, invalidValue
        public var errorDescription: String? {
            switch self {
            case .stale: "The product changed. Refresh this editor before editing."
            case .unsupported: "This value cannot be changed safely here. Edit it in Swift."
            case .invalidValue: "Enter a valid value within the field’s range."
            }
        }
    }

    struct Argument: Equatable, Sendable {
        let label: String
        let start: Int
        let colon: Int
        let value: Range<Int>
        let comma: Int?
        let lineEnd: Int
    }

    private let sources: [String: String]
    private let revisions: [String: String]
    public private(set) var sites: [Site] = []

    func revision(at path: String) -> String? { revisions[path] }

    public init(sources: [String: String], revisions: [String: String] = [:]) {
        self.sources = sources
        self.revisions = revisions
        guard sources.count <= 4096, sources.values.contains(where: { $0.contains("#Editor") }) else { return }
        var files: [EditableSourceScanner] = []
        var budget = 32 * 1_024 * 1_024
        for path in sources.keys.sorted() {
            guard let text = sources[path] else { continue }
            budget -= text.utf8.count
            guard budget >= 0, text.utf8.count <= 4 * 1_024 * 1_024,
                  let file = try? EditableSourceScanner(path: path, source: text) else { return }
            files.append(file)
        }

        let types = files.flatMap(\.types)
        let models = Dictionary(grouping: types, by: \.name)
        var indexed = [Site]()
        var fieldBudget = 65_536
        for file in files {
            for var site in file.sites {
                guard indexed.count < 4_096 else { return }
                if let matches = models[site.modelType], matches.count == 1, let model = matches.first,
                   !model.fields.isEmpty {
                    site.conformances = model.protocols
                    fieldBudget -= model.fields.count
                    guard fieldBudget >= 0 else { return }
                    site.modelPath = model.path
                    let supplied = Dictionary(uniqueKeysWithValues: site.arguments.map { ($0.label, $0) })
                    let names = model.fields.map(\.name)
                    site.propertyNames = names
                    // An unknown label or overload could change the meaning of the call.
                    if names.filter({ supplied[$0] != nil }) == site.arguments.map(\.label) {
                        for var field in model.fields {
                            if let argument = supplied[field.name] {
                                let literal = file.text(argument.value)
                                guard let value = Self.decode(literal, as: field.type) else { continue }
                                field.overrideValue = value
                            }
                            site.fields.append(field)
                        }
                    }
                }
                indexed.append(site)
            }
        }
        sites = indexed
    }

    /// Return one replacement buffer, leaving undo, autosave and disk conflict checks to the host.
    public func rewrite(_ edit: Edit, site id: String, field name: String,
                        sources current: [String: String], revisions now: [String: String] = [:]) throws -> Change {
        guard now == revisions, current.count == sources.count,
              Set(current.keys.map { Data($0.utf8) }) == Set(sources.keys.map { Data($0.utf8) }),
              sources.allSatisfy({ key, value in current[key]?.utf8.elementsEqual(value.utf8) == true })
        else { throw Failure.stale }
        guard let site = sites.first(where: { $0.id == id }), let model = site.modelPath,
              let field = site.fields.first(where: { $0.name == name }) else { throw Failure.unsupported }
        let path: String
        switch edit {
        case .setDefault: path = model
        case .setOverride, .removeOverride: path = site.path
        }
        guard let source = sources[path] else { throw Failure.stale }
        var bytes = Array(source.utf8)
        let position = site.arguments.firstIndex { $0.label == name }
        switch edit {
        case .setDefault(let value):
            bytes.replaceSubrange(field.literal, with: try Self.encode(value, for: field).utf8)
        case .setOverride(let value):
            let literal = try Self.encode(value, for: field)
            if let position {
                bytes.replaceSubrange(site.arguments[position].value, with: literal.utf8)
            } else {
                site.insert(name: name, literal: literal, in: &bytes)
            }
        case .removeOverride:
            guard let position else { throw Failure.unsupported }
            site.remove(position, in: &bytes)
        }
        return Change(path: path, source: String(decoding: bytes, as: UTF8.self), revision: now[path])
    }

    static func kind(of type: String) -> Kind? {
        switch type {
        case "Float", "Double", "CGFloat": .number
        case "Int", "UInt": .integer
        case "Bool": .boolean
        case "String": .string
        default: nil
        }
    }

    static func decode(_ literal: String, as type: String) -> String? {
        switch kind(of: type) {
        case .number:
            let digits = literal.drop(while: { $0 == "-" || $0 == "+" })
            guard digits.first?.isNumber == true, digits.last?.isNumber == true,
                  literal.utf8.allSatisfy({ (48...57).contains($0) || [43, 45, 46, 69, 101].contains($0) }),
                  !literal.contains(".e"), !literal.contains(".E"),
                  Double(literal)?.isFinite == true, type != "Float" || Float(literal)?.isFinite == true
            else { return nil }
            return literal
        case .integer:
            return (type == "Int" ? Int(literal) != nil : UInt(literal) != nil) ? literal : nil
        case .boolean:
            return ["true", "false"].contains(literal) ? literal : nil
        case .string:
            // Avoid treating interpolation, raw strings or multiline expressions as plain text.
            // A combining mark can share a grapheme cluster with a quote
            // or escape. Swift delimiters operate on individual scalars.
            let scalars = literal.unicodeScalars
            guard scalars.count >= 2, scalars.first == "\"", scalars.last == "\"" else { return nil }
            var decoded = ""
            var body = scalars.dropFirst().dropLast().makeIterator()
            while let character = body.next() {
                switch character {
                case "\"", "\n", "\r": return nil
                case "\\":
                    guard let escape = body.next() else { return nil }
                    switch escape {
                    case "\"", "\\": decoded.unicodeScalars.append(escape)
                    case "n": decoded.append("\n")
                    case "r": decoded.append("\r")
                    case "t": decoded.append("\t")
                    default: return nil
                    }
                default: decoded.unicodeScalars.append(character)
                }
            }
            return decoded
        case nil:
            return nil
        }
    }

    /// Joining characters form connected scripts and emoji sequences. Keep
    /// other invisible controls, including direction overrides, out of Swift.
    static func isSingleLine(_ value: String) -> Bool {
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
            .subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))
        return value.rangeOfCharacter(from: forbidden) == nil
    }

    static func encode(_ value: String, for field: Field) throws -> String {
        guard value.utf8.count <= 65_536 else { throw Failure.invalidValue }
        if field.kind == .string {
            guard !value.utf8.contains(0) else { throw Failure.invalidValue }
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\", options: .literal)
                .replacingOccurrences(of: "\"", with: "\\\"", options: .literal)
                .replacingOccurrences(of: "\n", with: "\\n", options: .literal)
                .replacingOccurrences(of: "\r", with: "\\r", options: .literal)
                .replacingOccurrences(of: "\t", with: "\\t", options: .literal)
            guard isSingleLine(escaped) else { throw Failure.invalidValue }
            return "\"" + escaped + "\""
        }
        guard decode(value, as: field.type) != nil else { throw Failure.invalidValue }
        if let range = field.range {
            guard let number = Double(value), range.contains(number) else { throw Failure.invalidValue }
        }
        return value
    }
}

private extension EditableSource.Site {
    func whitespace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
    func newline(_ byte: UInt8) -> Bool { byte == 10 || byte == 13 }

    func lineBreak(at index: Int, in bytes: [UInt8]) -> Int {
        bytes[index] == 10 && bytes[index - 1] == 13 ? index - 1 : index
    }

    func separator(before start: Int, in bytes: [UInt8]) -> String {
        guard let line = bytes[parentheses.lowerBound..<start].lastIndex(where: newline),
              bytes[(line + 1)..<start].allSatisfy(whitespace) else { return " " }
        let offset = lineBreak(at: line, in: bytes)
        return String(decoding: bytes[offset..<start], as: UTF8.self)
    }

    func insert(name: String, literal: String, in bytes: inout [UInt8]) {
        let pair = "\(name): \(literal)"
        let open = parentheses.lowerBound + 1
        let close = parentheses.upperBound - 1
        guard let last = arguments.last else {
            if let note = bytes[open..<close].firstIndex(where: { !whitespace($0) }) {
                bytes.insert(contentsOf: (pair + separator(before: note, in: bytes)).utf8, at: note)
            } else {
                bytes.replaceSubrange(open..<close, with: pair.utf8)
            }
            return
        }

        // Keep the previous argument's trailing note on its line and insert before
        // the next argument's leading comments, including multiline block comments.
        let later = propertyNames.drop(while: { $0 != name }).dropFirst()
        if let index = arguments.firstIndex(where: { later.contains($0.label) }) {
            let next = arguments[index]
            var lower = open
            if index > 0, let comma = arguments[index - 1].comma {
                let line = arguments[index - 1].lineEnd
                lower = line < next.start ? line : comma + 1
            }
            let start = bytes[lower..<next.start].firstIndex(where: { !whitespace($0) }) ?? next.start
            bytes.insert(contentsOf: (pair + "," + separator(before: start, in: bytes)).utf8, at: start)
            return
        }

        let suffix = last.comma == nil ? "" : ","
        var space = separator(before: last.start, in: bytes)
        if last.lineEnd < close {
            // Even a call starting inline may end with a // comment.
            if space == " " {
                let end = last.lineEnd
                let length = bytes[end] == 13 && bytes[end + 1] == 10 ? 2 : 1
                space = String(decoding: bytes[end..<(end + length)], as: UTF8.self) + "    "
            }
            bytes.insert(contentsOf: (space + pair + suffix).utf8, at: last.lineEnd)
            if last.comma == nil { bytes.insert(44, at: last.value.upperBound) }
        } else {
            let prefix = last.comma == nil ? "," : ""
            let end = bytes[last.value.upperBound..<close].lastIndex(where: { !whitespace($0) })
            let position = end.map { $0 + 1 } ?? last.value.upperBound
            bytes.insert(contentsOf: (prefix + space + pair + suffix).utf8, at: position)
        }
    }

    func remove(_ index: Int, in bytes: inout [UInt8]) {
        let argument = arguments[index]
        let previousComma = index > 0 ? arguments[index - 1].comma : nil
        let last = index + 1 == arguments.count
        let limit = last ? parentheses.upperBound - 1 : arguments[index + 1].start
        var start = argument.start
        var end = argument.comma.map { $0 + 1 } ?? argument.value.upperBound

        // Preserve comments even between the label, colon, literal and comma.
        // Only the scanner's token spans can be removed; a string may itself contain slashes.
        let gaps = [(start + argument.label.utf8.count)..<argument.colon,
                    (argument.colon + 1)..<argument.value.lowerBound,
                    argument.value.upperBound..<(argument.comma ?? end)]
        var notes = [UInt8]()
        for gap in gaps where bytes[gap].contains(47) {
            if !notes.isEmpty { notes.append(32) }
            let text = bytes[gap].drop(while: { $0 == 32 || $0 == 9 })
            notes += text
            while notes.last == 32 || notes.last == 9 { notes.removeLast() }
        }
        if notes.isEmpty {
            if let note = bytes[end..<limit].firstIndex(where: { !whitespace($0) }) {
                end = note
            } else if !last {
                end = limit
            } else {
                let lower = previousComma.map { $0 + 1 } ?? parentheses.lowerBound + 1
                if let note = bytes[lower..<start].lastIndex(where: { !whitespace($0) }) {
                    if let line = bytes[note..<start].lastIndex(where: newline) {
                        // Keep a line break before ')' if it would otherwise be swallowed by //.
                        start = bytes[end..<limit].contains(where: newline)
                            ? lineBreak(at: line, in: bytes) : line + 1
                    } else {
                        start = note + 1
                    }
                } else {
                    start = lower
                    if previousComma == nil { end = limit }
                }
            }
        }
        bytes.replaceSubrange(start..<end, with: notes)
        if argument.comma == nil, let previousComma { bytes.remove(at: previousComma) }
    }
}
