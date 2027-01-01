import Foundation
import ShakerGeometry

public struct Field: Hashable, Codable, Sendable {
    public var id: String
    public var label: String
    public var unit: String
    public var minimum: Float
    public var maximum: Float
    public var step: Float
    public var value: Float
    /// The last authored default for an input, separate from a slider override.
    public internal(set) var initialValue: Float?

    public func accepts(_ input: Float) -> Bool {
        input.isFinite && input >= minimum && input <= maximum
            && (step == 0 || abs(((input - minimum) / step).rounded() - (input - minimum) / step) < 0.0001)
    }
}

/// The same descriptors drive inspector controls and headless discovery.
/// A document records the current value along with its range and units.
@propertyWrapper
public struct SceneInput: Hashable, Codable, Sendable {
    public private(set) var projectedValue: Field
    public var wrappedValue: Float {
        get { projectedValue.value }
        set { projectedValue.value = newValue }
    }
    public init(
        wrappedValue: Float, _ id: String, _ label: String, _ range: ClosedRange<Float>,
        unit: String = "m", step: Float = 0, in inputs: SceneInputs? = nil
    ) {
        projectedValue = Field(
            id: id, label: label, unit: unit, minimum: range.lowerBound,
            maximum: range.upperBound, step: step, value: wrappedValue)
        if let inputs { projectedValue.value = inputs.register(projectedValue) }
    }
}

public enum SceneError: Error, Equatable, Sendable {
    case invalidField(String)
    case missingNode(String)
    case duplicateID(String)
    case invalidNode(String)
    case invalidComponent(String)
    case invalidDocument, budgetExceeded
}

public struct Vase: Hashable, Codable, Sendable {
    @SceneInput("height", "Height", 0.01...30) public var height: Float = 0.38
    @SceneInput("base", "Base radius", 0.001...10) public var base: Float = 0.078
    @SceneInput("neck", "Neck radius", 0.001...10) public var neck: Float = 0.044
    @SceneInput("bulge", "Bulge", 0...10) public var bulge: Float = 0.048
    @SceneInput("wall", "Wall thickness", 0.0001...0.5) public var wall: Float = 0.005
    @SceneInput("segments", "Segments", 8...256, unit: "", step: 1) public var segments: Float = 48

    public init(
        height: Float = 0.38, base: Float = 0.078, neck: Float = 0.044, bulge: Float = 0.048,
        wall: Float = 0.005, segments: Int = 48
    ) {
        self.height = height
        self.base = base
        self.neck = neck
        self.bulge = bulge
        self.wall = wall
        self.segments = Float(segments)
    }

    /// Resolved radii belong to a preview snapshot. The authoring model
    /// normally keeps this nil and evaluates its procedural source on edit.
    public private(set) var samples: [Float]?

    public func sampled(_ values: [Float]) throws -> Vase {
        var result = self
        result.samples = values
        try result.validate()
        return result
    }

    public func resolvedProfile() throws -> [Point2] {
        guard let samples else { return try profile() }
        var i = 0
        return try profile(rings: samples.count - 1) { _, _, _, _ in
            defer { i += 1 }
            return samples[i]
        }
    }

    public var fields: [Field] { [$height, $base, $neck, $bulge, $wall, $segments] }

    public mutating func set(_ id: String, value: Float) throws {
        guard let field = fields.first(where: { $0.id == id }), field.accepts(value) else {
            throw SceneError.invalidField(id)
        }
        var next = self
        next.samples = nil
        switch id {
        case "height": next.height = value
        case "base": next.base = value
        case "neck": next.neck = value
        case "bulge": next.bulge = value
        case "wall": next.wall = value
        case "segments": next.segments = value
        default: throw SceneError.invalidField(id)
        }
        try next.validate()
        self = next
    }

    public func validate() throws {
        for (field, standard) in zip(fields, Vase().fields) {
            var check = standard
            check.value = field.value
            guard check == field, standard.accepts(field.value) else { throw SceneError.invalidField(standard.id) }
        }
        if let samples {
            guard (3...513).contains(samples.count), samples.allSatisfy({ $0.isFinite && $0 > wall && $0 <= 32 })
            else { throw SceneError.invalidField("radius") }
        }
        guard wall < min(base, neck, height) else { throw SceneError.invalidField("wall") }
    }

    /// Radius is evaluated once per ring. A reloadable host can supply the
    /// exact same ABI using the normalized height, base, neck and bulge.
    public func profile(
        rings: Int = 32,
        radius: (Float, Float, Float, Float) throws -> Float = Vase.radiusV1
    ) throws -> [Point2] {
        try validate()
        guard (2...512).contains(rings) else { throw MeshError.invalidDimensions }
        var outside: [Point2] = []
        for i in 0...rings {
            let t = Float(i) / Float(rings)
            let r = try radius(t, base, neck, bulge)
            guard r.isFinite, r > wall, r <= 32 else { throw SceneError.invalidField("radius") }
            outside.append([r, t * height])
        }
        var section: [Point2] = [[0, 0]]
        section += outside
        for point in outside.reversed() {
            let h = wall + (height - wall) * (point.y / height)
            section.append([point.x - wall, h])
        }
        section.append([0, wall])
        return section
    }

    public static func radiusV1(_ t: Float, _ base: Float, _ neck: Float, _ bulge: Float) -> Float {
        base + (neck - base) * t + bulge * 4 * t * (1 - t)
    }
}

/// Store parametric descriptions in the document. Subdivision and tessellation
/// are resolved when an asset is needed and can be cached by this key.
public enum Geometry: Hashable, Codable, Sendable {
    case triangles(TriangleData)
    case box(size: Vector3, bevel: Float = 0, steps: Int = 3)
    case cylinder(radius: Float, height: Float, segments: Int = 48)
    case superellipsoid(size: Vector3, exponent: Float = 4, steps: Int = 12)
    case sphere(radius: Float, segments: Int = 32, rings: Int = 16)
    case torus(radius: Float, tube: Float, segments: Int = 48, sides: Int = 12)
    case lathe(profile: [Point2], segments: Int = 48, smooth: Bool = true)
    case extrude(contour: [Point2], depth: Float)
    case tube(path: [Vector3], radius: Float, sides: Int = 12, splineSteps: Int = 1)
    case spurGear(SpurGear)
    case vase(Vase)
    case sector(section: [Point2], start: Int, count: Int, divisions: Int)

    public func mesh() throws -> Mesh {
        switch self {
        case .triangles(let data): return try data.mesh()
        case .box(let size, let bevel, let steps): return try .box(size: size, bevel: bevel, steps: steps)
        case .cylinder(let radius, let height, let segments):
            return try .cylinder(radius: radius, height: height, segments: segments)
        case .superellipsoid(let size, let exponent, let steps):
            return try .superellipsoid(size: size, exponent: exponent, steps: steps)
        case .sphere(let r, let n, let m): return try .sphere(radius: r, segments: n, rings: m)
        case .torus(let r, let t, let n, let m): return try .torus(radius: r, tube: t, segments: n, sides: m)
        case .lathe(let profile, let n, let smooth):
            return try .lathe(profile: profile, segments: n, smooth: smooth)
        case .extrude(let contour, let depth): return try .extrude(contour, depth: depth)
        case .tube(let path, let radius, let sides, let steps):
            return try .tube(path: Mesh.spline(path, steps: steps), radius: radius, sides: sides)
        case .sector(let points, let start, let count, let divisions):
            return try .sector(section: points, start: start, count: count, divisions: divisions)
        case .spurGear(let wheel): return try wheel.mesh()
        case .vase(let vase):
            let section = try vase.resolvedProfile()
            return try .lathe(profile: section, segments: Int(vase.segments))
        }
    }
}
