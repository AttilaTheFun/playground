import Foundation

extension StudioDocument {
    public struct EditorLocation: Hashable, Sendable {
        public let path: String
        public let line: Int
        public let title: String
        public let modelPath: String
        public let companionPath: String
    }

    public static func editorTitles(in sources: [String: String]) -> [String: [String: String]] {
        editorLocations(in: sources).mapValues { $0.mapValues(\.title) }
    }

    /// Resolve a named #Editor { Type.factory() } or #Editor { Type.property }
    /// to selectable objects in that static Scene or Node declaration. Keys are
    /// source paths and site IDs. Neither Swift nor the package manifest runs.
    public static func editorLocations(in sources: [String: String]) -> [String: [String: EditorLocation]] {
        guard sources.count <= 4096 else { return [:] }
        var inventory = [TitleEntry]()
        for (path, source) in sources {
            if let entry = TitleEntry(path: path, source: source) { inventory.append(entry) }
        }
        return editorLocations(inventory)
    }

    /// Keep the file-local facts separately from name resolution. Editing one
    /// factory can invalidate a declaration in another module, but only the
    /// edited file must be tokenized again.
    struct TitleEntry: Sendable {
        fileprivate let count: Int
        fileprivate let requests: [StudioTitle.Request]
        fileprivate let candidates: [(StudioTitle.Key, StudioTitle.Match)]

        init?(path: String, source: String, sites: [Site]? = nil) {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 3, parts[0] == "Sources", path.hasSuffix(".swift") else { return nil }
            count = source.utf8.count
            let module = String(parts[1])
            let candidate = source.contains("static") && (source.contains("Scene") || source.contains("Node"))
            guard count <= 4 * 1024 * 1024, candidate || source.contains("#Editor"),
                  let start = module.first, start.isLetter || start == "_",
                  module.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                  let file = try? StudioTitle(source) else {
                requests = []
                candidates = []
                return
            }
            requests = (try? file.requests(module: module, path: path)) ?? []
            guard candidate, let members = try? file.members(), !members.isEmpty else {
                candidates = []
                return
            }
            let sites = sites ?? StudioDocument.sites(in: source)
            candidates = members.map { key, body in
                let objects = sites.filter { body.contains($0.scene) }
                // A single factory returning several possible scenes has no unique focus.
                let ids = Set(objects.map(\.scene)).count == 1 ? objects.map(\.id) : []
                return (key, StudioTitle.Match(module: module, path: path, ids: ids))
            }
        }
    }

    static func editorLocations(_ inventory: [TitleEntry]) -> [String: [String: EditorLocation]] {
        var budget = 32 * 1024 * 1024
        var requests = [StudioTitle.Request]()
        for entry in inventory {
            budget -= entry.count
            guard budget >= 0, entry.count <= 4 * 1024 * 1024 else { return [:] }
            requests += entry.requests
            guard requests.count <= 256 else { return [:] }
        }
        guard !requests.isEmpty else { return [:] }
        let modules = Set(requests.flatMap(\.modules))
        let keys = Set(requests.map(\.key))
        var matches = [StudioTitle.Key: [StudioTitle.Match]]()
        for file in inventory {
            for (key, match) in file.candidates where modules.contains(match.module) && keys.contains(key) {
                matches[key, default: []].append(match)
            }
        }
        var names = [String: [String: [EditorLocation]]]()
        for request in requests {
            guard let candidates = matches[request.key] else { continue }
            let visible = candidates.filter { request.modules.contains($0.module) }
            guard visible.count == 1, let match = visible.first else { continue }
            let name = request.key.owner + "." + request.key.member
            let location = EditorLocation(path: request.path, line: request.line, title: request.title,
                                          modelPath: match.path,
                                          companionPath: "Resources/\(match.module)/Studio/\(name).json")
            for id in match.ids { names[match.path, default: [:]][id, default: []].append(location) }
        }
        return names.compactMapValues { values in
            let unique = values.compactMapValues { $0.count == 1 ? $0.first : nil }
            return unique.isEmpty ? nil : unique
        }
    }
}

fileprivate struct StudioTitle {
    struct Key: Hashable {
        let owner: String
        let member: String
        let function: Bool
    }

    struct Request {
        let modules: Set<String>
        let key: Key
        let path: String
        let line: Int
        let title: String
    }

    struct Match {
        let module: String
        let path: String
        let ids: [String]
    }

    private let scanner: PreviewScanner
    private let tokens: [PreviewScanner.Token]

    init(_ source: String) throws {
        var input = PreviewScanner(source, mode: .insideMask)
        tokens = try input.topLevel()
        scanner = input
    }

    func requests(module: String, path: String) throws -> [Request] {
        var imports: Set<String> = [module]
        var result = [Request]()
        var conditional = 0
        var line = 1
        var offset = 0
        for (i, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            guard conditional == 0, scanner.startsDeclaration(i, tokens) else { continue }
            if token.text == "import", i + 1 < tokens.count {
                imports.insert(tokens[i + 1].text)
                continue
            }
            guard token.text == "#Editor", i + 2 < tokens.count, tokens[i + 1].text == "(",
                  tokens[i + 2].text == "{", i + 3 == tokens.count || tokens[i + 3].text == ";"
                    || scanner.startsDeclaration(i + 3, tokens) else { continue }
            let labels = try scanner.contents(of: tokens[i + 1])
            guard labels.count == 1, let label = labels.first, label.text == "\"" else { continue }
            let text = String(decoding: scanner.bytes[label.start..<label.end], as: UTF8.self)
            guard let title = EditableSource.decode(text, as: "String"),
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let body = try scanner.contents(of: tokens[i + 2])
            guard body.count == 3 || (body.count == 4 && body[3].text == "(" && body[3].empty),
                  body[1].text == "." else { continue }
            let key = Key(owner: body[0].text, member: body[2].text, function: body.count == 4)
            while offset < token.start {
                if scanner.bytes[offset] == 13 {
                    if scanner.bytes[offset + 1] == 10 { offset += 1 }
                    line += 1
                } else if scanner.bytes[offset] == 10 { line += 1 }
                offset += 1
            }
            result.append(Request(modules: imports, key: key, path: path, line: line, title: title))
        }
        return result
    }

    func members() throws -> [(Key, Range<Int>)] {
        var result = [(Key, Range<Int>)]()
        var conditional = 0
        for (i, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            guard conditional == 0, ["enum", "struct", "class", "extension"].contains(token.text),
                  i + 2 < tokens.count, tokens[i + 2].text == "{" else { continue }
            let owner = tokens[i + 1].text
            let members = try scanner.contents(of: tokens[i + 2])
            var depth = 0
            for (j, part) in members.enumerated() {
                if part.text == "#if" { depth += 1 }
                if part.text == "#endif" { depth -= 1 }
                guard depth == 0, part.text == "static", j + 5 < members.count else { continue }
                let function = members[j + 1].text == "func"
                let key = Key(owner: owner, member: members[j + 2].text, function: function)
                let index = j + (function ? 7 : 5)
                if function {
                    guard index < members.count, members[j + 3].text == "(", members[j + 3].empty,
                          members[j + 4].text == "-", members[j + 5].text == ">" else { continue }
                } else {
                    guard members[j + 1].text == "var", members[j + 3].text == ":" else { continue }
                }
                let body = members[index]
                guard ["Scene", "Node"].contains(members[index - 1].text), body.text == "{" else { continue }
                result.append((key, body.start..<body.end))
            }
        }
        return result
    }
}
