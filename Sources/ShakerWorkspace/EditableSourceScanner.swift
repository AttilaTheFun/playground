import Foundation

/// Read only file-scope declarations and direct labeled calls. The preview scanner
/// skips balanced groups, nested comments, string interpolation and regex literals.
struct EditableSourceScanner {
    typealias Token = PreviewScanner.Token
    typealias Argument = EditableSource.Argument
    typealias Field = EditableSource.Field
    typealias Site = EditableSource.Site

    struct Model {
        let path: String
        let name: String
        let fields: [Field]
        let protocols: Set<String>
    }

    let scanner: PreviewScanner
    private(set) var types: [Model] = []
    private(set) var sites: [Site] = []

    private static let access = ["public", "private", "fileprivate", "internal", "package", "nonisolated"]

    init(path: String, source: String) throws {
        var input = PreviewScanner(source, mode: .insideMask)
        let tokens = try input.topLevel()
        scanner = input
        var conditional = 0
        var line = 1, lineStart = 0, cursor = 0
        var occurrences = [String: Int]()
        for (index, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            if ["struct", "class", "actor", "enum", "typealias", "protocol"].contains(token.text),
               index + 1 < tokens.count {
                let name = tokens[index + 1].text
                var first = index
                while first > 0, Self.access.contains(tokens[first - 1].text) { first -= 1 }
                var fields: [Field] = []
                var protocols = Set<String>()
                let tail = tokens.dropFirst(index + 2)
                if conditional == 0, token.text == "struct", first > 0, tokens[first - 1].text == "@Editable",
                   let body = tail.drop(while: { [":", ".", ","].contains($0.text)
                       || (identifier($0.text) && !["struct", "class", "enum", "func"].contains($0.text)) }).first,
                   body.text == "{" {
                    fields = try properties(in: body)
                    // Only direct, unconditional Swift protocol names. Do
                    // not try to infer type aliases or generic constraints.
                    if tail.first?.text == ":" {
                        for part in tail.prefix(while: { $0.start < body.start }) where identifier(part.text) {
                            protocols.insert(part.text)
                        }
                    }
                }
                types.append(Model(path: path, name: name, fields: fields, protocols: protocols))
            }
            guard token.text == "#Editor", conditional == 0, scanner.startsDeclaration(index, tokens),
                  let call = try editor(in: tokens, at: index) else { continue }
            while cursor < token.start {
                if scanner.bytes[cursor] == 10 || scanner.bytes[cursor] == 13 {
                    if scanner.bytes[cursor] == 13, scanner.bytes[cursor + 1] == 10 { cursor += 1 }
                    line += 1
                    lineStart = cursor + 1
                }
                cursor += 1
            }
            let key = [path, call.name, call.model, call.editor ?? ""].map { "\($0.utf8.count):\($0)" }.joined()
            let order = occurrences[key, default: 0]
            occurrences[key] = order + 1
            let id = key + "#Editor" + String(order)
            sites.append(Site(id: id, path: path, line: line, column: token.start - lineStart + 1,
                              name: call.name, editorType: call.editor, modelType: call.model,
                              arguments: call.arguments, parentheses: call.parentheses))
        }
    }

    func text(_ span: Range<Int>) -> String {
        String(decoding: scanner.bytes[span], as: UTF8.self)
    }

    private struct Call {
        let name: String
        let model: String
        let editor: String?
        let arguments: [Argument]
        let parentheses: Range<Int>
    }

    private func identifier(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private func editor(in tokens: [Token], at index: Int) throws -> Call? {
        var rest = tokens.dropFirst(index + 1)
        var title: String?
        var editor: String?
        if let options = rest.first, options.text == "(" {
            var labels = ArraySlice(try scanner.contents(of: options))
            if let label = labels.first, label.text == "\"" {
                guard let name = EditableSource.decode(text(label.start..<label.end), as: "String") else { return nil }
                title = name
                labels = labels.dropFirst()
                if !labels.isEmpty {
                    guard labels.first?.text == "," else { return nil }
                    labels = labels.dropFirst()
                }
            }
            if !labels.isEmpty {
                let parts = labels.map(\.text)
                guard parts.count == 5, parts[0] == "using", parts[1] == ":", identifier(parts[2]),
                      parts[3] == ".", parts[4] == "self" else { return nil }
                editor = parts[2]
            }
            rest = rest.dropFirst()
        }
        guard let group = rest.first, group.text == "{" else { return nil }
        if let following = rest.dropFirst().first, following.text != ";" {
            guard scanner.startsDeclaration(rest.startIndex + 1, tokens),
                  ![".", "{", "("].contains(following.text) else { return nil }
        }
        var body = ArraySlice(try scanner.contents(of: group))
        if body.first?.text == "return" { body = body.dropFirst() }
        if body.last?.text == ";" { body = body.dropLast() }
        guard body.count == 2, let model = body.first?.text, identifier(model),
              let args = body.last, args.text == "(",
              let arguments = try arguments(ArraySlice(scanner.contents(of: args))) else { return nil }
        return Call(name: title ?? model, model: model, editor: editor,
                    arguments: arguments, parentheses: args.start..<args.end)
    }

    private func endsProperty(after previous: Token, before next: Token) -> Bool {
        if next.text == ";" { return true }
        guard scanner.bytes[previous.end..<next.start].contains(where: { $0 == 10 || $0 == 13 }) else { return false }
        return next.text.hasPrefix("@") || Self.access.contains(next.text)
            || ["var", "let", "func", "static", "enum", "struct", "typealias", "subscript"].contains(next.text)
    }

    private func arguments(_ input: ArraySlice<Token>) throws -> [Argument]? {
        var tokens = input
        var labels = Set<String>()
        var result = [Argument]()
        while let label = tokens.first {
            guard identifier(label.text), labels.insert(label.text).inserted,
                  let colon = tokens.dropFirst().first, colon.text == ":" else { return nil }
            tokens = tokens.dropFirst(2)
            let value = tokens.prefix(while: { $0.text != "," })
            guard let first = value.first, let last = value.last else { return nil }
            tokens = tokens.dropFirst(value.count)
            let lineEnd = try scanner.triviaLineEnd(at: tokens.first?.end ?? last.end)
            result.append(Argument(label: label.text, start: label.start, colon: colon.start,
                                   value: first.start..<last.end, comma: tokens.first?.start, lineEnd: lineEnd))
            tokens = tokens.dropFirst()
        }
        return result
    }

    private func properties(in group: Token) throws -> [Field] {
        let tokens = try scanner.contents(of: group)
        // An initializer or conditional field can change the model's available labels.
        guard !tokens.contains(where: { $0.text == "#if" || $0.text == "init" }) else { return [] }
        var fields: [Field] = []
        var names = Set<String>()
        for (index, token) in tokens.enumerated() where token.text == "@Editable" {
            let tail = tokens.dropFirst(index + 1)
            var declaration = tail
            var literal: Range<Int>?
            var bounds: ClosedRange<Double>?
            var label: String?
            if let marker = tail.first, marker.text == "(" {
                var options = ArraySlice(try scanner.contents(of: marker))
                if let first = options.first, first.text == "\"" {
                    guard let name = EditableSource.decode(text(first.start..<first.end), as: "String"),
                          !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          EditableSource.isSingleLine(name) else { continue }
                    label = name
                    options = options.dropFirst()
                    if !options.isEmpty {
                        guard options.first?.text == "," else { continue }
                        options = options.dropFirst()
                    }
                }
                guard let args = try arguments(options) else { continue }
                switch args.map(\.label) {
                case ["value"], ["value", "range"]:
                    guard label == nil else { continue }
                    literal = args[0].value
                case ["range"]: break
                case [] where label != nil: break
                default: continue
                }
                if let range = args.last, range.label == "range", text(range.value) != "nil" {
                    let values = text(range.value).components(separatedBy: "...").map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    guard values.count == 2, let low = Double(values[0]), let high = Double(values[1]),
                          low.isFinite, high.isFinite, low <= high else { continue }
                    bounds = low...high
                }
                declaration = declaration.dropFirst()
            }
            declaration = declaration.drop(while: { Self.access.contains($0.text) })
            let prefix = declaration.prefix(4)
            let header = prefix.map(\.text)
            guard header.count == 4, let type = prefix.last,
                  header[0] == "var", identifier(header[1]), header[2] == ":",
                  let kind = EditableSource.kind(of: header[3]) else { continue }
            let rest = declaration.dropFirst(4)
            if literal == nil {
                guard rest.first?.text == "=", let first = rest.dropFirst().first else { continue }
                var last = first
                for token in rest.dropFirst(2) {
                    if endsProperty(after: last, before: token) { break }
                    last = token
                }
                literal = first.start..<last.end
            } else if let next = rest.first, !endsProperty(after: type, before: next) {
                continue
            }
            guard let literal, let value = EditableSource.decode(text(literal), as: header[3]) else { continue }
            guard names.insert(header[1]).inserted else { return [] }
            fields.append(Field(name: header[1], label: label, type: header[3], kind: kind, range: bounds,
                                defaultValue: value, literal: literal))
        }
        return fields
    }
}
