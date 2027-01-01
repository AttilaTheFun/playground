import Foundation

/// The scanner uses absolute UTF-8 spans. It never reconstructs a call from
/// parsed arguments, so comments and unknown modifiers survive a change.
struct StudioDocumentScanner {
    typealias Token = PreviewScanner.Token
    typealias Site = StudioDocument.Site
    typealias Field = StudioDocument.Field
    typealias Arguments = [String: [Token]]

    private var scanner: PreviewScanner
    private var sites: [Site] = []
    private var occurrences: [String: Int] = [:]
    private var line = 1
    private var cursor = 0
    private var lineStart = 0
    private var budget = 8 * 1_024 * 1_024

    init(_ source: String) {
        scanner = PreviewScanner(source, mode: .insideMask)
    }

    mutating func read() throws -> [Site] {
        let top = try scanner.topLevel()
        try visit(top, scene: 0, materials: [:])
        return sites
    }

    private mutating func visit(_ tokens: [Token], scene: Int, materials: [String: StudioDocument.Surface]) throws {
        var conditional = 0
        var colors = materials
        var controlFlow = false
        for (i, token) in tokens.enumerated() {
            if token.text == "#if" { conditional += 1 }
            if token.text == "#endif" { conditional -= 1 }
            guard conditional == 0 else { continue }
            if ["if", "else", "switch", "while", "for", "repeat", "guard"].contains(token.text) {
                controlFlow = true
            }
            if controlFlow {
                if token.text == "{" || token.text == ";" { controlFlow = false }
                continue
            }
            if token.text == "let", i + 4 < tokens.count, tokens[i + 2].text == "=",
               tokens[i + 3].text == "Material", tokens[i + 4].text == "(",
               let parts = try arguments(tokens[i + 4]) {
                colors[tokens[i + 1].text] = try surface(parts)
            }
            if token.text == "{" {
                // A group with its own transform would need a parent basis
                // before its children could move in world coordinates.
                if (i >= 2 && tokens[i - 2].text == "#Editor") || (i > 0 && tokens[i - 1].text == "#Editor") { continue }
                if i >= 2, tokens[i - 2].text == "Node", i + 1 < tokens.count, tokens[i + 1].text == "." { continue }
                // A computed Node property or factory has its own local origin.
                // Keep separate assemblies in the same file independently selectable.
                let assembly = i >= 2 && tokens[i - 1].text == "Node"
                    && [":", ">"].contains(tokens[i - 2].text)
                let scope = assembly || (i >= 2 && tokens[i - 2].text == "Scene") ? token.start : scene
                budget -= token.end - token.start
                guard budget >= 0 else { throw EditableSource.Failure.unsupported }
                try visit(scanner.contents(of: token), scene: scope, materials: colors)
                continue
            }
            guard ["Vase", "Node"].contains(token.text), i + 1 < tokens.count, tokens[i + 1].text == "(",
                  (i == 0 || ![".", "func", "case", "macro", "@"].contains(tokens[i - 1].text)),
                  let args = try arguments(tokens[i + 1]),
                  var site = try model(token, arguments: args) else { continue }
            var j = i + 2
            var transforms = Set<String>()
            var material = args["material"]
            var systems = [String: Arguments]()
            var collider = false
            var explicitID: String?
            var safeToInsert = (scene != 0 && scanner.startsDeclaration(i, tokens)) || token.text == "Node"
            var customPrefix = false
            var supported = true
            while j < tokens.count, tokens[j].text == "." {
                guard j + 2 < tokens.count, tokens[j + 2].text == "(" else { safeToInsert = false; break }
                let method = tokens[j + 1].text
                let call = try arguments(tokens[j + 2])
                if ["positioned", "rotated", "scaled"].contains(method) {
                    safeToInsert = true
                    guard let call, try transform(method, call, site: &site, used: &transforms) else {
                        supported = false
                        break
                    }
                } else if method == "material" {
                    material = call?["0"]
                    safeToInsert = true
                } else if method == "physical" || method == "destructible" {
                    guard systems[method] == nil else { supported = false; break }
                    systems[method] = call ?? [:]
                } else if method == "collider" {
                    collider = true
                } else if method == "identified" {
                    explicitID = string(call?["0"])
                    safeToInsert = true
                } else if method == "named", let name = string(call?["0"]) {
                    site.name = name
                } else if token.text == "Vase", j == i + 2 {
                    // A custom modifier on a concrete model can return another
                    // type. Inserting a Node-producing call before it is unsafe.
                    customPrefix = true
                }
                j += 3
            }
            guard supported else { continue }
            if let material {
                if material.count == 2, material[0].text == "." { site.material = material[1].text }
                if material.count == 1 { site.surface = colors[material[0].text] }
                // Only edit an inline material. A shared constant can affect
                // other objects, even in files outside the selected scene.
                if material.count == 2, material[0].text == "Material", material[1].text == "(",
                   let parts = try arguments(material[1]) {
                    site.surface = try surface(parts)
                    if let rgb = parts["1"], let values = try vector(rgb),
                       values.allSatisfy({ (0...1).contains($0.number) }) {
                        _ = append(values, keys: ["red", "green", "blue"], to: &site)
                    }
                    parameters(["metallic", "roughness"], in: parts, site: &site)
                }
            }
            if let body = systems["physical"], body["mass"] != nil {
                parameters(["mass", "bounce", "friction"], in: body, site: &site)
            }
            if let fracture = systems["destructible"], fracture["energy"] != nil {
                parameters(["energy", "pieces"], in: fracture, site: &site)
            }
            // PhysicsWorld only accepts axis-aligned static box colliders.
            if collider {
                guard !transforms.contains(where: { $0.hasPrefix("rotation") }) else { continue }
                transforms.formUnion(["rotationX", "rotationY", "rotationZ"])
            }
            if safeToInsert, !customPrefix, j == tokens.count || tokens[j].text != "{" {
                addMissingTransforms(to: &site, used: transforms, at: tokens[i + 1].end)
            }
            guard !site.fields.isEmpty else { continue }
            let binding = i >= 2 && tokens[i - 1].text == "=" ? tokens[i - 2].text : nil
            let identity = explicitID ?? binding ?? site.id
            site.nodeID = explicitID ?? (site.shape == "vase" ? "vase" : site.id)
            let key = "studio/\(site.shape)/\(identity)"
            let count = occurrences[key, default: 0]
            occurrences[key] = count + 1
            site.name = explicitID ?? binding ?? site.name
            site.id = key + "#\(count)"
            site.scene = scene
            guard sites.count < 256 else { throw EditableSource.Failure.unsupported }
            sites.append(site)
        }
    }

    private mutating func model(_ token: Token, arguments: Arguments) throws -> Site? {
        var shape = "vase", id = "Vase", params = arguments
        if token.text == "Node" {
            guard let label = string(arguments["0"]), let geometry = arguments["geometry"], geometry.count == 3,
                  geometry[0].text == ".", geometry[2].text == "(", geometry[1].text != "vase",
                  let fields = try self.arguments(geometry[2]) else { return nil }
            shape = geometry[1].text
            id = label
            params = fields
        }
        guard let keys = StudioDocument.geometry[shape] else { return nil }
        while cursor < token.start {
            if scanner.bytes[cursor] == 10 || scanner.bytes[cursor] == 13 {
                if scanner.bytes[cursor] == 13, scanner.bytes[cursor + 1] == 10 { cursor += 1 }
                line += 1
                lineStart = cursor + 1
            }
            cursor += 1
        }
        var site = Site(id: id, name: string(arguments["name"]) ?? id, shape: shape,
                        line: line, column: token.start - lineStart + 1)
        if shape == "box" {
            guard let size = params.removeValue(forKey: "size"), let dimensions = try vector(size),
                  append(dimensions, keys: ["width", "height", "depth"], to: &site) else { return nil }
        }
        guard params.keys.allSatisfy(keys.contains) else { return nil }
        if shape == "box", !["width", "height", "depth"].allSatisfy({ params[$0] == nil }) { return nil }
        if ["cylinder", "sphere", "torus"].contains(shape), params["radius"] == nil { return nil }
        if shape == "cylinder", params["height"] == nil { return nil }
        if shape == "torus", params["tube"] == nil { return nil }
        for key in keys {
            guard let tokens = params[key] else { continue }
            let integer = ["steps", "segments", "sides", "rings"].contains(key)
            guard let value = number(tokens, integer: integer),
                  let field = Field(key, value: value.number, shape: shape, integer: integer,
                                    destination: .literal(value.span)) else { return nil }
            site.fields.append(field)
        }
        return site
    }

    private func transform(_ method: String, _ call: Arguments, site: inout Site,
                           used: inout Set<String>) throws -> Bool {
        guard let value = call["0"] else { return false }
        switch method {
        case "positioned":
            guard call.count == 1, used.insert(method).inserted, let xyz = try vector(value) else { return false }
            return append(xyz, keys: ["x", "y", "z"], to: &site)
        case "scaled":
            guard call.count == 1, used.insert(method).inserted else { return false }
            if let xyz = try vector(value) { return append(xyz, keys: ["scaleX", "scaleY", "scaleZ"], to: &site) }
            guard let scale = number(value) else { return false }
            return append([scale], keys: ["scale"], to: &site)
        default:
            var axis = "rotationY"
            if let around = call["around"] {
                guard call.count == 2, let xyz = try vector(around)?.map(\.number),
                      let i = [[1.0, 0, 0], [0, 1, 0], [0, 0, 1]].firstIndex(of: xyz) else { return false }
                axis = ["rotationX", "rotationY", "rotationZ"][i]
            } else if call.count != 1 { return false }
            guard used.insert(axis).inserted, let angle = number(value) else { return false }
            site.rotationOrder.append(axis)
            return append([angle], keys: [axis], to: &site)
        }
    }

    private func addMissingTransforms(to site: inout Site, used: Set<String>, at offset: Int) {
        func add(_ key: String, _ prefix: String, _ suffix: String, value: Double = 0) {
            if let field = Field(key, value: value, shape: site.shape, destination: .modifier(offset, prefix, suffix)) {
                site.fields.append(field)
            }
        }
        if !used.contains("positioned") {
            add("x", ".positioned([", ", 0, 0])")
            add("y", ".positioned([0, ", ", 0])")
            add("z", ".positioned([0, 0, ", "])")
        }
        for (key, axis) in [("rotationX", "[1, 0, 0]"), ("rotationY", "[0, 1, 0]"), ("rotationZ", "[0, 0, 1]")]
            where !used.contains(key) {
            add(key, ".rotated(", ", around: \(axis))")
            site.rotationOrder.insert(key, at: 0)
        }
        if !used.contains("scaled") { add("scale", ".scaled(", ")", value: 1) }
    }

    private typealias Literal = (number: Double, span: Range<Int>)

    private func surface(_ parts: Arguments) throws -> StudioDocument.Surface? {
        guard let rgb = parts["1"], let channels = try vector(rgb)?.map(\.number),
              channels.allSatisfy({ (0...1).contains($0) }) else { return nil }
        func value(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let tokens = parts[key], let literal = number(tokens), range.contains(literal.number)
            else { return fallback }
            return literal.number
        }
        let pattern = parts["pattern"] ?? []
        return .init(color: channels, metallic: value("metallic", 0...1, 0),
                     roughness: value("roughness", 0...1, 0.5),
                     pattern: pattern.count == 2 && pattern[0].text == "." ? pattern[1].text : "solid",
                     frequency: value("frequency", 0.0001...10000, 1))
    }

    private func parameters(_ names: [String], in arguments: Arguments, site: inout Site) {
        for name in names {
            let integer = name == "pieces"
            guard let tokens = arguments[name], let value = number(tokens, integer: integer),
                  let field = Field(name, value: value.number, shape: site.shape, integer: integer,
                                    destination: .literal(value.span)) else { continue }
            site.fields.append(field)
        }
    }

    private func append(_ values: [Literal], keys: [String], to site: inout Site) -> Bool {
        for (value, key) in zip(values, keys) {
            guard let field = Field(key, value: value.number, shape: site.shape, destination: .literal(value.span))
            else { return false }
            site.fields.append(field)
        }
        return true
    }

    private func number(_ tokens: [Token], integer: Bool = false) -> Literal? {
        guard let first = tokens.first, let last = tokens.last else { return nil }
        let span = first.start..<last.end
        let text = String(decoding: scanner.bytes[span], as: UTF8.self)
        guard EditableSource.decode(text, as: integer ? "Int" : "Float") != nil,
              let number = Double(text) else { return nil }
        return (number, span)
    }

    private func vector(_ tokens: [Token]) throws -> [Literal]? {
        guard tokens.count == 1, let group = tokens.first, group.text == "[",
              let parts = try arguments(group), parts.count == 3,
              let x = number(parts["0"] ?? []), let y = number(parts["1"] ?? []),
              let z = number(parts["2"] ?? []) else { return nil }
        return [x, y, z]
    }

    private func string(_ tokens: [Token]?) -> String? {
        guard let tokens, tokens.count == 1, let token = tokens.first, token.text == "\"" else { return nil }
        let text = String(decoding: scanner.bytes[token.start..<token.end], as: UTF8.self)
        return EditableSource.decode(text, as: "String")
    }

    private func arguments(_ group: Token) throws -> Arguments? {
        var result = Arguments()
        let tokens = try scanner.contents(of: group)
        for (index, part) in tokens.split(omittingEmptySubsequences: false, whereSeparator: { $0.text == "," }).enumerated() {
            if part.isEmpty, part.startIndex == tokens.endIndex { break }
            let labeled = part.count >= 3 && part[part.startIndex + 1].text == ":"
            guard let first = part.first else { return nil }
            let key = labeled ? first.text : String(index)
            guard result[key] == nil else { return nil }
            result[key] = Array(part.dropFirst(labeled ? 2 : 0))
        }
        return result
    }
}
