import Foundation

/// The value in Editor.swift is separate from the executable package
/// manifest. Hosts read the literal declarations without loading a plug-in.
public struct EditorConfiguration: Equatable, Sendable {
    public enum Navigator: String, Sendable { case files, content }
    public let editors: [EditorRegistration]
    public let tools: [ToolRegistration]
    public let navigator: Navigator
    /// Omitting tools enables the defaults of each built-in editor.
    /// An explicit list replaces those defaults, including the empty list.
    public init(editors: [EditorRegistration], tools: [ToolRegistration]? = nil, navigator: Navigator = .files) {
        self.editors = editors
        self.tools = tools ?? ToolRegistration.defaults(for: editors)
        self.navigator = navigator
    }

    public static let standard = Self(editors: [.source, .studio, .image, .audio, .deck, .document, .spreadsheet, .circuit, .fabrication])
    public var allowsSource: Bool { editors.contains(.source) }
    public var allowsNewMedia: Bool {
        editors.contains { [.image, .audio, .deck, .document, .spreadsheet].contains($0) }
    }

    /// Retain the author's preferred order. A single model can have more
    /// than one representation (for instance a waveform and a piano roll).
    public func matching(type: String, conformances: Set<String> = []) -> [EditorRegistration] {
        editors.filter {
            switch $0.accepts {
            case .type(let name): type == name
            case .conforming(let name): conformances.contains(name)
            case .source: true
            }
        }
    }
}

public struct EditorRegistration: Hashable, Identifiable, Sendable {
    public enum Subject: Hashable, Sendable {
        case type(String)
        case conforming(to: String)
        case source
    }

    public let name: String
    public let product: String
    public let type: String
    public let accepts: Subject
    public let symbol: String
    public var id: String { product + "." + type }

    public static func editor(_ name: String, product: String, type: String,
                              accepts: Subject, symbol: String = "square.and.pencil") -> Self {
        Self(name: name, product: product, type: type, accepts: accepts, symbol: symbol)
    }

    public static let source = editor("Swift Source", product: "Shaker", type: "SwiftSourceEditor",
                                      accepts: .source, symbol: "swift")
    public static let studio = editor("3D Studio", product: "Shaker", type: "StudioEditor",
                                      accepts: .conforming(to: "Entity"), symbol: "cube")
    public static let image = editor("Image", product: "Shaker", type: "ImageEditor",
                                     accepts: .conforming(to: "ImageContent"), symbol: "photo")
    public static let circuit = editor("Circuit Board", product: "Shaker", type: "CircuitEditor",
                                       accepts: .conforming(to: "CircuitLayout"), symbol: "cpu")
    public static let fabrication = editor("Part Design", product: "Shaker", type: "FabricationEditor",
                                           accepts: .conforming(to: "FabricationPart"), symbol: "hexagon")
    public static let document = editor("Document", product: "Shaker", type: "DocumentEditor",
                                        accepts: .type("Document"), symbol: "doc.richtext")
    public static let spreadsheet = editor("Spreadsheet", product: "Shaker", type: "SpreadsheetEditor",
                                           accepts: .type("Spreadsheet"), symbol: "tablecells")
    public static let deck = editor("Deck", product: "Shaker", type: "DeckEditor",
                                    accepts: .type("Deck"), symbol: "rectangle.on.rectangle.angled")
    public static let audio = editor("Audio", product: "Shaker", type: "AudioEditor",
                                     accepts: .conforming(to: "Audio"), symbol: "waveform")
}

extension EditorConfiguration {
    public enum Failure: Error, LocalizedError, Equatable, Sendable {
        case invalid, duplicate, oversized
        public var errorDescription: String? {
            switch self {
            case .invalid: "Editor.swift must declare a literal EditorConfiguration. No code was run."
            case .duplicate: "Editor.swift lists the same editor or tool twice."
            case .oversized: "Editor.swift is too large. Use at most 64 KiB and 64 registrations."
            }
        }
    }

    public init(manifest: String) throws {
        guard manifest.utf8.count <= 65_536 else { throw Failure.oversized }
        var reader = LiteralReader(input: manifest[...])
        self = try reader.configuration()
    }

    private struct LiteralReader {
        var input: Substring

        mutating func skip() {
            while !input.isEmpty {
                if input.first?.isWhitespace == true { input.removeFirst() }
                else if input.hasPrefix("//") { input = input.drop(while: { !$0.isNewline }) }
                else { return }
            }
        }

        mutating func take(_ text: String) -> Bool {
            skip()
            guard input.hasPrefix(text) else { return false }
            let rest = input.dropFirst(text.count)
            if text.last?.isLetter == true, let first = rest.first,
               first.isLetter || first.isNumber || first == "_" { return false }
            input = rest
            return true
        }

        mutating func require(_ text: String) throws {
            guard take(text) else { throw Failure.invalid }
        }

        mutating func string(identifier: Bool = true, dotted: Bool = false) throws -> String {
            try require("\"")
            guard let end = input.firstIndex(of: "\"") else { throw Failure.invalid }
            let value = String(input[..<end])
            input = input[input.index(after: end)...]
            guard !value.isEmpty, value.utf8.count <= 180, !value.contains("\\"),
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw Failure.invalid }
            if identifier {
                let names = dotted ? value.components(separatedBy: ".") : [value]
                guard names.allSatisfy({ name in
                    (name.first?.isLetter == true || name.first == "_") &&
                        name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
                }) else { throw Failure.invalid }
            }
            return value
        }

        mutating func registration() throws -> EditorRegistration {
            try require(".")
            if take("source") { return .source }
            if take("studio") { return .studio }
            if take("circuit") { return .circuit }
            if take("fabrication") { return .fabrication }
            if take("audio") { return .audio }
            if take("deck") { return .deck }
            if take("document") { return .document }
            if take("spreadsheet") { return .spreadsheet }
            if take("image") { return .image }
            try require("editor")
            try require("(")
            let name = try string(identifier: false)
            try require(",")
            try require("product")
            try require(":")
            let product = try string()
            try require(",")
            try require("type")
            try require(":")
            let type = try string(dotted: true)
            try require(",")
            try require("accepts")
            try require(":")
            try require(".")
            let subject: EditorRegistration.Subject
            if take("type") {
                try require("(")
                subject = .type(try string(dotted: true))
            } else {
                try require("conforming")
                try require("(")
                try require("to")
                try require(":")
                subject = .conforming(to: try string(dotted: true))
            }
            try require(")")
            var symbol = "square.and.pencil"
            if take(",") {
                try require("symbol")
                try require(":")
                symbol = try string(identifier: false)
            }
            try require(")")
            return .editor(name, product: product, type: type, accepts: subject, symbol: symbol)
        }

        mutating func tool() throws -> ToolRegistration {
            try require(".")
            if take("liveTrace") { return .liveTrace }
            if take("reconstructSound") { return .reconstructSound }
            try require("tool")
            try require("(")
            let name = try string(identifier: false)
            try require(",")
            try require("product")
            try require(":")
            let product = try string()
            guard product != "Shaker", product != "_" else { throw Failure.invalid }
            try require(",")
            try require("type")
            try require(":")
            let type = try string(dotted: true)
            try require(",")
            try require("input")
            try require(":")
            let input = try string(dotted: true)
            try require(",")
            try require("output")
            try require(":")
            let output = try string(dotted: true)
            var symbol = "wand.and.stars"
            if take(",") {
                try require("symbol")
                try require(":")
                symbol = try string(identifier: false)
            }
            try require(")")
            return .tool(name, product: product, type: type, input: input, output: output, symbol: symbol)
        }

        mutating func configuration() throws -> EditorConfiguration {
            try require("import")
            try require("ShakerEditorDescription")
            try require("let")
            try require("editors")
            try require("=")
            try require("EditorConfiguration")
            try require("(")
            try require("editors")
            try require(":")
            try require("[")
            var editors = [EditorRegistration]()
            var seen = Set<String>()
            while !take("]") {
                guard editors.count < 64 else { throw Failure.oversized }
                let editor = try registration()
                guard seen.insert(editor.id).inserted else { throw Failure.duplicate }
                editors.append(editor)
                if !take(",") { try require("]"); break }
            }
            guard !editors.isEmpty else { throw Failure.invalid }
            var tools: [ToolRegistration]?
            var more = take(",")
            if more && take("tools") {
                try require(":")
                try require("[")
                var registered = [ToolRegistration]()
                var seenTools = Set<String>()
                while !take("]") {
                    guard editors.count + registered.count < 64 else { throw Failure.oversized }
                    let tool = try tool()
                    guard seenTools.insert(tool.id).inserted else { throw Failure.duplicate }
                    registered.append(tool)
                    if !take(",") { try require("]"); break }
                }
                tools = registered
                more = take(",")
            }
            var navigator: Navigator = .files
            if more {
                try require("navigator")
                try require(":")
                try require(".")
                if take("content") { navigator = .content }
                else { try require("files") }
            }
            try require(")")
            skip()
            guard input.isEmpty else { throw Failure.invalid }
            return EditorConfiguration(editors: editors, tools: tools, navigator: navigator)
        }
    }
}
