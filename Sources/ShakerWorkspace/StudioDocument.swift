import Foundation

/// A static projection of editable Swift models. A gesture produces one proposed
/// change. Hosts reindex the resulting draft after applying it through undo.
///
/// For a custom model, declare an @Editable String named shape ("vase", "box",
/// "sphere", "cylinder" or "torus"), or give the model that type name. Expose
/// the matching dimensions and any of x/y/z, rotationX/Y/Z (radians), scale,
/// red/green/blue, metallic and roughness as numeric @Editable fields. The
/// #Editor site and its struct may be in separate files of the same product.
public struct StudioDocument: Equatable, Sendable {
    /// Read-only appearance from a literal Swift material. A named material
    /// can be shared by many objects, so these values never grant edit access.
    public struct Surface: Equatable, Sendable {
        public let color: [Double]
        public let metallic: Double
        public let roughness: Double
        public let pattern: String
        public let frequency: Double
    }

    public struct Site: Identifiable, Equatable, Sendable {
        public internal(set) var id: String
        public internal(set) var name: String
        public internal(set) var nodeID: String?
        public let shape: String
        public let line: Int
        public let column: Int
        public internal(set) var fields: [Field] = []
        public internal(set) var material: String?
        public internal(set) var surface: Surface?
        public var color: [Double]? { surface?.color }
        public internal(set) var rotationOrder: [String] = []
        var scene: Int = 0

        public subscript(_ key: String) -> Double? {
            fields.first { $0.name == key }?.value
        }
    }

    public struct Field: Identifiable, Equatable, Sendable {
        public var id: String { name }
        public let name: String
        public let range: ClosedRange<Double>
        public let integer: Bool
        public fileprivate(set) var value: Double
        let destination: Destination

        init?(_ name: String, value: Double, shape: String, range: ClosedRange<Double>? = nil,
              integer: Bool = false, destination: Destination) {
            guard let bounds = StudioDocument.bounds(name, shape: shape), bounds.contains(value),
                  range?.contains(value) != false, !integer || value.rounded() == value else { return nil }
            let limits = range.map { bounds.clamped(to: $0) } ?? bounds
            guard limits.lowerBound < limits.upperBound else { return nil }
            self.name = name
            self.value = value
            self.range = limits
            self.integer = integer
            self.destination = destination
        }
    }

    enum Destination: Equatable, Sendable {
        case model
        case literal(Range<Int>)
        case modifier(Int, String, String)
    }

    public struct Change: Equatable, Sendable {
        public let siteID: String
        public let field: String
        public let value: String
        public var edit: EditableSource.Edit { .setOverride(value) }
    }

    public let siteID: String
    public private(set) var objects: [Site]
    public private(set) var change: Change?
    let snapshot: String?
    // A gesture compares its starting document with the current one. An
    // explicit override can equal the inherited value, and Undo can restore
    // identical text while invalidating the original draft revision.
    private var declaration: EditableSource.Site?
    private var declarationRevision: String?
    private var modelRevision: String?
    public internal(set) var companion: Companion?

    /// Geometry and material payloads are plain data here. Only a rendering
    /// host can decode the supported types and enforce the mesh budget.
    public struct Companion: Decodable, Equatable, Sendable {
        public struct Instance: Decodable, Equatable, Sendable {
            public let path: String
            public let geometry: Int
            public let material: Int
            public let poses: [Int]
        }
        public let instances: [Instance]
        public let geometries: [String]
        public let materials: [String]
        public let anchorMaterials: [String: Int]
        public let transforms: [String]
    }

    public static func sites(in source: String) -> [Site] {
        guard source.utf8.count <= 4 * 1_024 * 1_024,
              source.contains("Node") || source.contains("Vase") else { return [] }
        var scan = StudioDocumentScanner(source)
        return (try? scan.read()) ?? []
    }

    public init?(source: String, siteID: String) {
        self.init(source: source, siteID: siteID, sites: Self.sites(in: source))
    }

    init?(source: String, siteID: String, sites: [Site]) {
        guard let selected = sites.first(where: { $0.id == siteID }) else { return nil }
        self.siteID = siteID
        self.snapshot = source
        objects = sites.filter { $0.scene == selected.scene }
    }

    public init?(index: EditableSource, siteID: String) {
        guard let site = index.sites.first(where: { $0.id == siteID }) else { return nil }
        let fields = Dictionary(uniqueKeysWithValues: site.fields.map { ($0.name, $0) })
        let shape: String
        if site.propertyNames.contains("shape") {
            guard let field = fields["shape"], field.kind == .string else { return nil }
            shape = field.value.lowercased()
        } else {
            shape = site.modelType.lowercased()
        }
        guard Self.geometry[shape] != nil else { return nil }
        var object = Site(id: site.id, name: site.name, shape: shape, line: site.line, column: site.column)
        // Preview defaults are only for absent parameters. A dynamic override or
        // out-of-range dimension must never silently render a different shape.
        for name in site.propertyNames where Self.bounds(name, shape: shape) != nil {
            guard let field = fields[name], field.kind == .number || field.kind == .integer,
                  let number = Double(field.value),
                  let parameter = Field(name, value: number, shape: shape, range: field.range,
                                        integer: field.kind == .integer, destination: .model) else { return nil }
            object.fields.append(parameter)
        }
        guard !object.fields.isEmpty else { return nil }
        object.rotationOrder = ["rotationX", "rotationY", "rotationZ"]
        self.siteID = siteID
        snapshot = nil
        declaration = site
        declarationRevision = index.revision(at: site.path)
        modelRevision = site.modelPath.flatMap(index.revision(at:))
        objects = [object]
    }

    /// Start each gesture from the same snapshot. A second change requires a
    /// newly indexed draft so a preview cannot silently drop an earlier edit.
    public func setting(_ field: String, to value: Double, on id: String? = nil) throws -> Self {
        guard change == nil, let i = objects.firstIndex(where: { $0.id == (id ?? siteID) }),
              let j = objects[i].fields.firstIndex(where: { $0.name == field }) else {
            throw EditableSource.Failure.unsupported
        }
        let parameter = objects[i].fields[j]
        guard parameter.range.contains(value), !parameter.integer || value.rounded() == value else {
            throw EditableSource.Failure.invalidValue
        }
        var result = self
        result.objects[i].fields[j].value = value
        let object = result.objects[i]
        if object.shape == "vase" {
            let limit = min(object["base"] ?? 0.078, object["neck"] ?? 0.044, object["height"] ?? 0.38)
            guard Float(object["wall"] ?? 0.005) < Float(limit) else { throw EditableSource.Failure.invalidValue }
        } else if object.shape == "box" {
            let side = min(object["width"] ?? 1, object["height"] ?? 1, object["depth"] ?? 1)
            guard Float(object["bevel"] ?? 0) < Float(side) / 2 else { throw EditableSource.Failure.invalidValue }
        } else if object.shape == "torus" {
            guard Float(object["tube"] ?? 0.1) < Float(object["radius"] ?? 0.5)
            else { throw EditableSource.Failure.invalidValue }
        }
        let text = parameter.integer ? String(Int(value)) : String(value)
        result.change = Change(siteID: object.id, field: field, value: text)
        return result
    }

    /// For ordinary Swift model calls. For #Editor sites, pass change.edit,
    /// change.siteID and change.field to EditableSource.rewrite instead.
    public func replacing(in source: String) throws -> String {
        guard let snapshot, let change,
              let object = objects.first(where: { $0.id == change.siteID }),
              let field = object.fields.first(where: { $0.name == change.field }) else {
            throw EditableSource.Failure.unsupported
        }
        guard snapshot.utf8.elementsEqual(source.utf8) else { throw EditableSource.Failure.stale }
        var bytes = Array(source.utf8)
        switch field.destination {
        case .model: throw EditableSource.Failure.unsupported
        case .literal(let span): bytes.replaceSubrange(span, with: change.value.utf8)
        case .modifier(let offset, let prefix, let suffix):
            bytes.insert(contentsOf: (prefix + change.value + suffix).utf8, at: offset)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static let geometry = [
        "vase": ["height", "base", "neck", "bulge", "wall", "segments"],
        "box": ["width", "height", "depth", "bevel", "steps"],
        "sphere": ["radius", "segments", "rings"],
        "cylinder": ["radius", "height", "segments"],
        "torus": ["radius", "tube", "segments", "sides"],
    ]

    private static func bounds(_ key: String, shape: String) -> ClosedRange<Double>? {
        switch key {
        case "x", "y", "z": return -10000...10000
        case "rotationX", "rotationY", "rotationZ": return -1000...1000
        case "scale", "scaleX", "scaleY", "scaleZ": return 0.001...1000
        case "red", "green", "blue", "roughness", "metallic": return 0...1
        case "mass": return 0.00001...1_000_000
        case "bounce": return 0...1
        case "friction": return 0...2
        case "energy": return 0.0001...1_000_000
        case "pieces": return 3...32
        default: break
        }
        guard geometry[shape]?.contains(key) == true else { return nil }
        switch key {
        case "height" where shape == "vase": return 0.01...30
        case "base", "neck": return 0.001...10
        case "wall": return 0.0001...0.5
        case "bulge": return 0...10
        case "segments": return (shape == "vase" ? 8.0 : 3.0)...256
        case "rings", "sides": return 3...128
        case "steps": return 1...16
        case "bevel": return 0...100
        default: return 0.0001...1000
        }
    }
}
