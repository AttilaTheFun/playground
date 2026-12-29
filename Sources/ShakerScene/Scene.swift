import ShakerGeometry
import ShakerMaterials

/// Components are named by the package that interprets them. An editor can
/// inspect and preserve a document without linking the corresponding runtime.
public struct Component: Codable, Equatable, Sendable {
    public var type: String
    public var fields: [Field]
    public init(_ type: String, _ fields: [Field]) {
        self.type = type
        self.fields = fields
    }
    public subscript(_ id: String) -> Float? { fields.first { $0.id == id }?.value }
}

public protocol SystemModifier: Sendable {
    var component: Component { get }
}

public struct Light: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case point, sun }
    public var kind: Kind
    public var color: Vector3
    public var intensity: Float
    public var radius: Float
    public init(_ kind: Kind, color: Vector3 = .one, intensity: Float = 1, radius: Float = 0.05) {
        self.kind = kind
        self.color = color
        self.intensity = intensity
        self.radius = radius
    }
}

public struct Camera: Equatable, Codable, Sendable {
    public var eye: Vector3
    public var target: Vector3
    public var up: Vector3
    public var verticalFOV: Float
    /// Aperture radius and focal-plane distance in scene metres. Nil
    /// aperture means pinhole. Nil distance focuses on the camera target.
    public var apertureRadius: Float?
    public var focusDistance: Float?

    public init(
        eye: Vector3 = [0.8, 0.65, 1.2], target: Vector3 = [0, 0.2, 0], up: Vector3 = [0, 1, 0],
        verticalFOV: Float = 0.75, apertureRadius: Float? = nil, focusDistance: Float? = nil
    ) {
        self.eye = eye
        self.target = target
        self.up = up
        self.verticalFOV = verticalFOV
        self.apertureRadius = apertureRadius
        self.focusDistance = focusDistance
    }
    public var forward: Vector3 { (target - eye).normalized() }
    public var right: Vector3 { cross(forward, up).normalized() }
    public var vertical: Vector3 { cross(right, forward) }
    public var isValid: Bool {
        eye.finite && target.finite && up.finite && right.lengthSquared > 0.99 && verticalFOV > 0.001
            && verticalFOV < Float.pi
            && (apertureRadius ?? 0).isFinite && (apertureRadius ?? 0) >= 0
            && (focusDistance ?? 1).isFinite && (focusDistance ?? 1) > 0
    }
}

public protocol Model: Sendable {
    var node: Node { get }
}

@resultBuilder public enum SceneBuilder {
    public static func buildExpression<M: Model>(_ value: M) -> [Node] { [value.node] }
    public static func buildExpression(_ values: [Node]) -> [Node] { values }
    public static func buildBlock(_ values: [Node]...) -> [Node] { values.flatMap { $0 } }
    public static func buildArray(_ values: [[Node]]) -> [Node] { values.flatMap { $0 } }
    public static func buildEither(first values: [Node]) -> [Node] { values }
    public static func buildEither(second values: [Node]) -> [Node] { values }
    public static func buildOptional(_ values: [Node]?) -> [Node] { values ?? [] }
}

public struct Node: Codable, Equatable, Model {
    /// Locally unique within the parent. Path-based selection survives a
    /// change to a display name or a reorder of siblings.
    public var id: String
    public var name: String
    public var transform = Transform.identity
    public var geometry: Geometry?
    public var subdivision = 0
    public var material: Material
    public var light: Light?
    public var components: [Component] = []
    public var asset: AssetReference?
    public var children: [Node]
    public var hidden = false
    public var node: Node { self }

    public init(
        _ id: String, name: String? = nil, geometry: Geometry? = nil,
        material: Material = .clay, light: Light? = nil,
        @SceneBuilder children: () -> [Node] = { [] }
    ) {
        self.id = id
        self.name = name ?? id
        self.geometry = geometry
        self.material = material
        self.light = light
        self.children = children()
    }

    public func mesh() throws -> Mesh? {
        try geometry?.mesh().subdivided(levels: subdivision)
    }

    public mutating func modifyMaterials(_ apply: (inout Material) -> Void) {
        if geometry != nil { apply(&material) }
        for i in children.indices { children[i].modifyMaterials(apply) }
    }

    public func component(_ name: String) -> Component? { components.first { $0.type == name } }

    public mutating func install(_ component: Component) {
        if let i = components.firstIndex(where: { $0.type == component.type }) {
            components[i] = component
        } else {
            components.append(component)
        }
    }
}

extension Vase: Model {
    public var node: Node { Node("vase", name: "Vase", geometry: .vase(self), material: .porcelain) }
}

extension Model {
    public func identified(_ id: String) -> Node {
        var n = node
        n.id = id
        return n
    }
    public func named(_ name: String) -> Node {
        var n = node
        n.name = name
        return n
    }
    public func positioned(_ position: Vector3) -> Node {
        var n = node
        n.transform.position = position
        return n
    }
    public func rotated(_ radians: Float, around axis: Vector3 = [0, 1, 0]) -> Node {
        var n = node
        n.transform.rotation = Quaternion(axis: axis, radians: radians) * n.transform.rotation
        return n
    }
    public func scaled(_ scale: Vector3) -> Node {
        var n = node
        n.transform.scale *= scale
        return n
    }
    public func scaled(_ factor: Float) -> Node { scaled(Vector3(repeating: factor)) }
    public func subdivided(_ levels: Int = 1) -> Node {
        var n = node
        n.subdivision = levels
        return n
    }

    public func system(_ modifier: some SystemModifier) -> Node {
        var n = node
        n.install(modifier.component)
        return n
    }

    public func material(_ surface: Material) -> Node {
        var n = node
        n.modifyMaterials { $0 = surface }
        return n
    }

    public func modifier(_ modifier: some MaterialModifier) -> Node {
        var n = node
        n.modifyMaterials { $0 = modifier.apply(to: $0) }
        return n
    }

    public func finish(_ layer: Material.Finish, amount: Float) -> Node {
        var n = node
        n.modifyMaterials { $0 = $0.applying(layer, amount: amount) }
        return n
    }
    public func oak() -> Node { material(.oak) }
    public func steel() -> Node { material(.steel) }
    public func varnished(amount: Float = 0.8) -> Node { finish(.varnish, amount: amount) }
    public func scratched(amount: Float = 0.5) -> Node { finish(.scratches, amount: amount) }
    public func dusty(amount: Float = 0.45) -> Node { finish(.dust, amount: amount) }
    public func dirty(amount: Float = 0.5) -> Node { finish(.dirt, amount: amount) }
    public func rusty(amount: Float = 0.55) -> Node { finish(.rust, amount: amount) }
    public func wet(amount: Float = 1) -> Node { finish(.wet, amount: amount) }
}

public struct Scene: Equatable, Codable, Sendable {
    public var name: String
    public var camera: Camera
    public var roots: [Node]
    public var background: Vector3
    public var environment: EnvironmentMap?
    public var inputs: [Field]?
    public init(
        _ name: String, camera: Camera = Camera(), background: Vector3 = [0.12, 0.15, 0.2],
        environment: EnvironmentMap? = nil, @SceneBuilder content: () -> [Node]
    ) {
        self.environment = environment
        self.name = name
        self.camera = camera
        self.background = background
        self.roots = content()
    }

    public func visit(_ body: (String, Node) throws -> Void) rethrows {
        func walk(_ nodes: [Node], prefix: String) throws {
            for node in nodes {
                let path = prefix + node.id
                try body(path, node)
                try walk(node.children, prefix: path + "/")
            }
        }
        try walk(roots, prefix: "")
    }

    public func node(at path: String) -> Node? {
        var list = roots
        var node: Node?
        for id in path.split(separator: "/", omittingEmptySubsequences: false) {
            guard let item = list.first(where: { $0.id == id }) else { return nil }
            node = item
            list = item.children
        }
        return node
    }

    public mutating func edit(_ path: String, _ mutation: (inout Node) throws -> Void) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        func update(_ list: inout [Node], at i: Int) throws {
            guard let index = list.firstIndex(where: { $0.id == parts[i] }) else {
                throw SceneError.missingNode(path)
            }
            if i == parts.count - 1 {
                var next = list[index]
                try mutation(&next)
                list[index] = next
            } else {
                try update(&list[index].children, at: i + 1)
            }
        }
        try update(&roots, at: 0)
    }

    public func validate() throws {
        guard camera.isValid, background.finite, environment?.isValid != false else {
            throw SceneError.invalidDocument
        }
        if let inputs {
            guard inputs.count <= 128, inputs.allSatisfy(SceneInputs.valid),
                Set(inputs.map(\.id)).count == inputs.count
            else { throw SceneError.invalidField("inputs") }
        }
        var budget = 100_000
        func validate(_ nodes: [Node], depth: Int) throws {
            guard depth <= 128 else { throw SceneError.budgetExceeded }
            var ids = Set<String>()
            for node in nodes {
                budget -= 1
                guard budget >= 0 else { throw SceneError.budgetExceeded }
                guard ids.insert(node.id).inserted else { throw SceneError.duplicateID(node.id) }
                let q = node.transform.rotation
                guard !node.id.isEmpty, !node.id.contains("/"), node.transform.invertible,
                    abs(q.vector.lengthSquared + q.scalar * q.scalar - 1) < 0.0001,
                    node.material.isValid, (0...6).contains(node.subdivision)
                else { throw SceneError.invalidNode(node.id) }
                if let l = node.light {
                    guard l.color.finite, l.intensity.isFinite, l.intensity >= 0, l.radius.isFinite, l.radius >= 0
                    else {
                        throw SceneError.invalidNode(node.id)
                    }
                }
                var types = Set<String>()
                for c in node.components {
                    guard !c.type.isEmpty, types.insert(c.type).inserted,
                        Set(c.fields.map(\.id)).count == c.fields.count,
                        c.fields.allSatisfy({
                            $0.minimum.isFinite && $0.maximum.isFinite && $0.step.isFinite && $0.step >= 0
                                && $0.accepts($0.value)
                        })
                    else {
                        throw SceneError.invalidComponent(c.type)
                    }
                }
                if case .vase(let v) = node.geometry { try v.validate() }
                try validate(node.children, depth: depth + 1)
            }
        }
        try validate(roots, depth: 0)
    }
}
