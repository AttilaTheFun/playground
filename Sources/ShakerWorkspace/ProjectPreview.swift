import Foundation

/// A single-file SwiftUI preview. Matching and rewriting are local text
/// operations. Neither the source nor a package manifest is evaluated here.
public struct ProjectPreview: Sendable, Equatable {
    public let name: String
    public let source: String

    public enum Entry: Equatable, Sendable { case none, command, app }

    /// Only an App conformance on the main declaration launches a GUI.
    /// Comments, string literals and imports alone don't supply one.
    public static func entry(in source: String) -> Entry {
        guard source.contains("@main") else { return .none }
        var scanner = PreviewScanner(source, mode: .mask)
        guard let tokens = try? scanner.topLevel() else {
            // Preserve the standalone app check when the preview scanner
            // can't tokenize a construct supported by the Swift compiler.
            let lines = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            let main = lines.contains { $0 == "@main" || $0.hasPrefix("@main ") }
            return main && lines.contains("import SwiftUI") ? .app : .none
        }
        guard let start = tokens.firstIndex(where: { $0.text == "@main" }) else { return .none }
        let header = tokens[start...].prefix { $0.text != "{" }
        let conformances = header.drop { $0.text != ":" }
        return conformances.contains { $0.text == "App" } ? .app : .command
    }

    /// Check identifiers even in nested canImport conditions. A name in a
    /// comment or string literal doesn't introduce a package dependency.
    static func usesIdentifier(_ name: String, in source: String) throws -> Bool {
        guard source.contains(name) else { return false }
        var scan = PreviewScanner(source, mode: .mask)
        return try scan.usesIdentifier(name)
    }

    /// Prepare the authored app for a compiler without Xcode's preview macros.
    public static func application(_ source: String) throws -> String {
        guard source.contains("#Preview") else { return source }
        var scan = PreviewScanner(source, mode: .mask)
        _ = try scan.topLevel()
        guard !scan.removed.isEmpty else { return source }
        return String(decoding: scan.masked(scan.removed), as: UTF8.self)
    }

    /// Keep shared declarations in a companion file when another source
    /// supplies the preview entry point. Preserve diagnostic byte offsets.
    public static func declarations(_ source: String) throws -> String {
        guard source.contains("@main") || source.contains("#Preview") else { return source }
        var scan = PreviewScanner(source, mode: .mask)
        let tokens = try scan.topLevel()
        var removed = scan.removed
        removed += try scan.apps(in: tokens, allowMultiple: true)
        return String(decoding: scan.masked(removed), as: UTF8.self)
    }

    /// Source order distinguishes repeated names, including two declarations
    /// on the same physical line. Lines are one-based, indices are zero-based.
    public struct Choice: Equatable, Sendable {
        public let index: Int
        public let line: Int
        public let name: String
        public let label: String
    }

    /// Scan for gutter positions without generating any preview source.
    public static func choices(in source: String) throws -> [Choice] {
        guard source.contains("#Preview") else { return [] }
        var scan = PreviewScanner(source)
        let (blocks, _) = try scan.previewRanges()
        let counts = Dictionary(grouping: blocks, by: \.name)
        var line = 1
        var cursor = 0
        return blocks.enumerated().map { index, block in
            while cursor < block.range.lowerBound {
                let byte = scan.bytes[cursor]
                if byte == 13 || (byte == 10 && (cursor == 0 || scan.bytes[cursor - 1] != 13)) { line += 1 }
                cursor += 1
            }
            let label = counts[block.name]?.count == 1 ? block.name : "\(block.name) · \(index + 1)"
            return Choice(index: index, line: line, name: block.name, label: label)
        }
    }

    /// Compile each selected body as the sole entry point in App.swift. Keep
    /// original line numbers, including those inside multiline preview blocks.
    public static func previews(_ source: String) throws -> [Self] {
        try previews(source, index: nil)
    }

    /// Generate only the requested alternative, even in a large source file.
    public static func preview(_ source: String, index: Int) throws -> Self {
        guard let result = try previews(source, index: index).first else {
            throw PreviewFailure(description: "Choose a SwiftUI preview in this file.")
        }
        return result
    }

    private static func previews(_ source: String, index: Int?) throws -> [Self] {
        guard source.contains("#Preview") else { return [] }
        var scan = PreviewScanner(source)
        let (all, removed) = try scan.previewRanges()
        let blocks = index.map { all.indices.contains($0) ? [all[$0]] : [] } ?? all
        guard !blocks.isEmpty else { return [] }
        let host = "import SwiftUI; @main private struct _ShakerPreview: SwiftUI.App { " +
            "var body: some SwiftUI.Scene { SwiftUI.WindowGroup "
        // A page full of macros could otherwise multiply one source into
        // gigabytes. Keep the set of alternatives within one ProjectFile.
        guard blocks.count <= (64 * 1024 * 1024) / (scan.bytes.count + host.utf8.count + 4) else {
            throw PreviewFailure(description: "The generated previews exceed 64 MiB. Split them across files.")
        }
        let base = scan.masked(removed)
        return blocks.map { block in
            var bytes = base
            bytes.replaceSubrange(block.body, with: scan.bytes[block.body])
            if block.range.upperBound > block.body.upperBound { bytes[block.range.upperBound - 1] = 59 }
            bytes.insert(contentsOf: " } }".utf8, at: block.body.upperBound)
            bytes.insert(contentsOf: host.utf8, at: block.range.lowerBound)
            return Self(name: block.name, source: String(decoding: bytes, as: UTF8.self))
        }
    }
}

private struct PreviewFailure: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
}

/// A bounded delimiter scanner for the two supported declarations. Tokens
/// inside groups never enter the top-level declaration list.
struct PreviewScanner {
    enum Mode { case choose, mask, insideMask }
    struct Token {
        let text: String
        let start: Int
        let end: Int
        var empty = false
    }

    struct Block {
        let name: String
        let range: Range<Int>
        let body: Range<Int>
    }

    mutating func previewRanges() throws -> ([Block], [Range<Int>]) {
        let tokens = try topLevel()
        let blocks = try previews(in: tokens)
        guard !blocks.isEmpty else { return ([], []) }
        let removed = try blocks.map(\.range) + apps(in: tokens, allowMultiple: false)
        return (blocks, removed)
    }

    let bytes: [UInt8]
    private var mode: Mode
    private(set) var removed: [Range<Int>] = []
    private var index = 0
    private var search: String?
    private var found = false
    private var previewable: Int?
    private var nestedMain: Int?

    init(_ source: String, mode: Mode = .choose) {
        self.mode = mode
        bytes = Array(source.utf8)
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { index = 3 }
    }

    private func error(_ at: Int, _ message: String) -> PreviewFailure {
        let line = bytes.prefix(at).reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        return PreviewFailure(description: "Line \(line): \(message)")
    }

    func masked(_ ranges: [Range<Int>]) -> [UInt8] {
        var result = bytes
        for range in ranges {
            for i in range where bytes[i] != 10 && bytes[i] != 13 { result[i] = 32 }
        }
        return result
    }

    func startsDeclaration(_ i: Int, _ tokens: [Token]) -> Bool {
        guard i > 0 else { return true }
        let previous = tokens[i - 1]
        if previous.text == ";" { return true }
        guard !["=", ".", ",", ":", ">", "return"].contains(previous.text),
              !previous.text.hasPrefix("@"),
              !(i > 1 && previous.text == "(" && tokens[i - 2].text.hasPrefix("@")) else { return false }
        return bytes[previous.end..<tokens[i].start].contains { $0 == 10 || $0 == 13 }
    }

    private func end(after i: Int, in tokens: [Token]) throws -> Int {
        if i + 1 < tokens.count {
            let next = tokens[i + 1]
            if next.text == ";" { return bytes[next.start] == 59 ? next.end : tokens[i].end }
            guard startsDeclaration(i + 1, tokens), ![".", ":", "{", "("].contains(next.text) else {
                throw error(next.start, "Unexpected text after a preview or app declaration.")
            }
        }
        return tokens[i].end
    }

    func previews(in tokens: [Token]) throws -> [Block] {
        var blocks: [Block] = []
        var conditional = 0
        for (i, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            guard token.text == "#Preview" else { continue }
            guard conditional == 0, startsDeclaration(i, tokens) else {
                throw error(token.start, "Put #Preview at file scope outside conditional compilation.")
            }
            var j = i + 1
            var name = "Preview \(blocks.count + 1)"
            if j < tokens.count && tokens[j].text == "(" {
                let group = tokens[j]
                var label = self
                label.index = group.start + 1
                guard let text = try label.next(depth: 0), text.text == "\"",
                      text.end > text.start + 2, bytes[text.start] == 34,
                      !bytes[text.start + 1..<text.end - 1].contains(where: { [34, 92, 10, 13].contains($0) }),
                      try label.next(depth: 0)?.text == ")" else {
                    throw error(group.start, "Use one plain quoted #Preview name without interpolation or traits.")
                }
                name = String(decoding: bytes[text.start + 1..<text.end - 1], as: UTF8.self)
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw error(text.start, "Give the preview a name or omit the parentheses.")
                }
                j += 1
            }
            guard j < tokens.count, tokens[j].text == "{", !tokens[j].empty else {
                throw error(token.start, "Expected #Preview { View() } or #Preview(\"Name\") { View() }.")
            }
            let body = tokens[j].start..<tokens[j].end
            if let previewable, body.contains(previewable) {
                throw error(previewable, "Move @Previewable properties into a SwiftUI view.")
            }
            let range = token.start..<(try end(after: j, in: tokens))
            blocks.append(Block(name: name, range: range, body: body))
        }
        return blocks
    }

    func apps(in tokens: [Token], allowMultiple: Bool) throws -> [Range<Int>] {
        if let nestedMain { throw error(nestedMain, "Put the @main app at file scope.") }
        var entries: [Range<Int>] = []
        var conditional = 0
        for (i, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            guard token.text == "@main" else { continue }
            let first = i > 0 && tokens[i - 1].text == "@MainActor" ? i - 1 : i
            let unsupported = "Preview requires at most one file-scope @main struct conforming to SwiftUI.App."
            guard (allowMultiple || entries.isEmpty), conditional == 0, startsDeclaration(first, tokens) else {
                throw error(token.start, unsupported)
            }
            var j = i + 1
            func take(_ name: String) -> Bool {
                guard j < tokens.count, tokens[j].text == name else { return false }
                j += 1
                return true
            }
            _ = take("@MainActor")
            _ = take("public") || take("private") || take("internal") || take("fileprivate") || take("package")
            guard take("struct"), j < tokens.count, identifier(bytes[tokens[j].start]) else {
                throw error(token.start, unsupported)
            }
            j += 1
            guard take(":"), !take("SwiftUI") || take("."), take("App"), take("{") else {
                throw error(token.start, unsupported)
            }
            entries.append(tokens[first].start..<(try end(after: j - 1, in: tokens)))
        }
        return entries
    }

    mutating func usesIdentifier(_ name: String) throws -> Bool {
        search = name
        var previous: String?
        while !found, let token = try next(depth: 0, after: previous) {
            previous = token.text
        }
        return found
    }

    mutating func topLevel() throws -> [Token] {
        var tokens: [Token] = []
        while let token = try next(depth: 0, after: tokens.last?.text) {
            guard !["}", ")", "]"].contains(token.text) else {
                throw error(token.start, "Unexpected closing delimiter.")
            }
            tokens.append(token)
        }
        return tokens
    }

    /// Reuse the same delimiter and trivia rules for a selected source group.
    /// Offsets remain relative to the original file's UTF-8 bytes.
    func contents(of group: Token) throws -> [Token] {
        var scan = self
        scan.index = group.start + 1
        var result: [Token] = []
        while let token = try scan.next(depth: 1, after: result.last?.text), token.start < group.end - 1 {
            result.append(token)
        }
        return result
    }

    private func identifier(_ byte: UInt8) -> Bool {
        byte == 95 || byte >= 128 || (65...90).contains(byte) || (97...122).contains(byte)
    }

    /// The end of a trailing comment, or the next token on this line.
    /// Only stop at line breaks outside nested block comments.
    func triviaLineEnd(at start: Int) throws -> Int {
        var scan = self
        scan.index = start
        try scan.trivia(stoppingAtNewline: true)
        return scan.index
    }

    private mutating func trivia(stoppingAtNewline: Bool = false) throws {
        while index < bytes.count {
            if stoppingAtNewline && (bytes[index] == 10 || bytes[index] == 13) { return }
            if [9, 10, 11, 12, 13, 32].contains(bytes[index]) { index += 1; continue }
            guard bytes[index] == 47, index + 1 < bytes.count else { return }
            if bytes[index + 1] == 47 {
                index += 2
                while index < bytes.count && bytes[index] != 10 && bytes[index] != 13 { index += 1 }
            } else if bytes[index + 1] == 42 {
                let start = index
                var nesting = 1
                index += 2
                while nesting > 0 {
                    guard index + 1 < bytes.count else { throw error(start, "Unclosed block comment.") }
                    if bytes[index] == 47 && bytes[index + 1] == 42 { nesting += 1; index += 2 }
                    else if bytes[index] == 42 && bytes[index + 1] == 47 { nesting -= 1; index += 2 }
                    else { index += 1 }
                }
            } else { return }
        }
    }

    /// Run only needs the macro's extent. Its labels, traits, placement and
    /// body can be unsupported by the preview picker. Parse the groups on
    /// a copy so attributes inside the omitted text never affect the app.
    private func previewEnd(at start: Int, depth: Int) throws -> Int {
        var scan = self
        scan.mode = .insideMask
        try scan.trivia()
        let arguments = scan.take(40)
        if arguments {
            _ = try scan.group("(", close: ")", start: scan.index - 1, depth: depth)
        }
        var end = scan.index
        try scan.trivia()
        if scan.take(123) {
            _ = try scan.group("{", close: "}", start: scan.index - 1, depth: depth)
            end = scan.index
        } else if !arguments {
            throw error(start, "Expected arguments or a body after #Preview.")
        }
        // Keep attached modifiers and labeled closures such as a widget's
        // timeline: { ... } with the macro, never a following declaration.
        while true {
            try scan.trivia()
            if scan.take(59) { return scan.index }
            let modifier = scan.take(46)
            guard scan.index < bytes.count, identifier(bytes[scan.index]) else { break }
            while scan.index < bytes.count, identifier(bytes[scan.index]) || (48...57).contains(bytes[scan.index]) {
                scan.index += 1
            }
            try scan.trivia()
            if modifier {
                if scan.take(40) {
                    _ = try scan.group("(", close: ")", start: scan.index - 1, depth: depth)
                    end = scan.index
                    continue
                }
            } else if !scan.take(58) { break }
            try scan.trivia()
            guard scan.take(123) else { break }
            _ = try scan.group("{", close: "}", start: scan.index - 1, depth: depth)
            end = scan.index
        }
        return end
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        guard index < bytes.count, bytes[index] == byte else { return false }
        index += 1
        return true
    }

    /// A slash in a value position may be the division operator, e.g.
    /// reduce(1, /) or (/). Commit only to a literal closed on this line.
    private func bareRegexEnd() -> Int? {
        var cursor = index + 1
        guard cursor < bytes.count, ![9, 10, 13, 32].contains(bytes[cursor]) else { return nil }
        var groups = 0, sets = 0, braces = 0
        while cursor < bytes.count {
            switch bytes[cursor] {
            case 10, 13: return nil
            case 47 where sets == 0: return groups == 0 && braces == 0 ? cursor + 1 : nil
            case 91: sets += 1
            case 93:
                guard sets > 0 else { return nil }
                sets -= 1
            case 40 where sets == 0: groups += 1
            case 41 where sets == 0:
                guard groups > 0 else { return nil }
                groups -= 1
            case 123 where sets == 0: braces += 1
            case 125 where sets == 0:
                guard braces > 0 else { return nil }
                braces -= 1
            case 92:
                cursor += 1
                guard cursor < bytes.count, bytes[cursor] != 10, bytes[cursor] != 13 else { return nil }
            default: break
            }
            cursor += 1
        }
        return nil
    }

    private mutating func next(depth: Int, after previous: String? = nil) throws -> Token? {
        try trivia()
        guard index < bytes.count else { return nil }
        guard depth < 128 else { throw error(index, "Preview nesting is too deep.") }
        let start = index
        while index < bytes.count && bytes[index] == 35 { index += 1 }
        let hashes = index - start
        if hashes == 0, bytes[index] == 47,
           previous == nil || ["=", ":", ",", ";", "return"].contains(previous),
           let end = bareRegexEnd() {
            index = end
            return Token(text: "\"", start: start, end: index)
        }
        if index < bytes.count && (bytes[index] == 34 || (hashes > 0 && bytes[index] == 47)) {
            try string(hashes: hashes, depth: depth)
            return Token(text: "\"", start: start, end: index)
        }
        if hashes == 0 {
            index += 1
            switch bytes[start] {
            case 123: return try group("{", close: "}", start: start, depth: depth)
            case 40: return try group("(", close: ")", start: start, depth: depth)
            case 91: return try group("[", close: "]", start: start, depth: depth)
            default: break
            }
        }
        if hashes > 0 || bytes[start] == 64 || identifier(bytes[start]) || (48...57).contains(bytes[start]) {
            while index < bytes.count && (identifier(bytes[index]) || (48...57).contains(bytes[index])) {
                index += 1
            }
        }
        let word = String(decoding: bytes[start..<index], as: UTF8.self)
        if let search, word == search { found = true }
        if word == "@Previewable" { previewable = start }
        if depth > 0 && word == "@main" { nestedMain = start }
        if word == "#Preview" {
            if mode == .mask {
                index = try previewEnd(at: start, depth: depth)
                removed.append(start..<index)
                return Token(text: ";", start: start, end: index)
            }
            if mode == .choose && depth > 0 { throw error(start, "Put #Preview at file scope.") }
        }
        return Token(text: word, start: start, end: index)
    }

    private mutating func group(_ open: String, close: String, start: Int, depth: Int) throws -> Token {
        var previous: String?
        while let token = try next(depth: depth + 1, after: previous) {
            if token.text == close { return Token(text: open, start: start, end: index, empty: previous == nil) }
            guard !["}", ")", "]"].contains(token.text) else { break }
            previous = token.text
        }
        throw error(start, "Expected \(close) to close \(open).")
    }

    // Skip ordinary, raw and multiline strings, including balanced Swift
    // interpolations. Extended regex literals use the same hash convention.
    private mutating func string(hashes: Int, depth: Int) throws {
        let start = index
        let quote = bytes[start]
        let count = quote == 34 && bytes[index...].starts(with: [34, 34, 34]) ? 3 : 1
        let pounds = Array(repeating: UInt8(35), count: hashes)
        let end = Array(repeating: quote, count: count) + pounds
        index += count
        while index < bytes.count {
            if bytes[index] == quote && bytes[index...].starts(with: end) {
                index += end.count
                return
            }
            if count == 1 && hashes == 0 && (bytes[index] == 10 || bytes[index] == 13) { break }
            if bytes[index] == 92 && bytes[(index + 1)...].starts(with: pounds) {
                index += 1 + hashes
                guard index < bytes.count else { break }
                if quote == 34 && bytes[index] == 40 {
                    index += 1
                    _ = try group("(", close: ")", start: index - 1, depth: depth)
                    continue
                }
            }
            index += 1
        }
        throw error(start, "Unclosed string or regex literal.")
    }
}
