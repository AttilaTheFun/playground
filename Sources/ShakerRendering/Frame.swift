import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// Composed affine basis. Unlike decomposed TRS it retains shear when a
/// rotated child is nested under a nonuniformly scaled parent.
public struct Basis: Sendable, Equatable {
    public var origin: Vector3 = .zero
    public var x: Vector3 = [1, 0, 0]
    public var y: Vector3 = [0, 1, 0]
    public var z: Vector3 = [0, 0, 1]

    public init() {}
    public var determinant: Float { dot(x, cross(y, z)) }
    public func direction(_ v: Vector3) -> Vector3 { x * v.x + y * v.y + z * v.z }
    public func point(_ p: Vector3) -> Vector3 { origin + direction(p) }
    public func normal(_ n: Vector3) -> Vector3 {
        let cofactor = cross(y, z) * n.x + cross(z, x) * n.y + cross(x, y) * n.z
        return (cofactor * (determinant < 0 ? -1 : 1)).normalized()
    }
    public func localDirection(_ p: Vector3) -> Vector3 {
        Vector3(dot(p, cross(y, z)), dot(p, cross(z, x)), dot(p, cross(x, y))) / determinant
    }
    public func localPoint(_ p: Vector3) -> Vector3 { localDirection(p - origin) }
    public func appending(_ child: Transform) -> Basis {
        var result = Basis()
        result.origin = point(child.position)
        result.x = direction(child.direction([1, 0, 0]))
        result.y = direction(child.direction([0, 1, 0]))
        result.z = direction(child.direction([0, 0, 1]))
        return result
    }
}

public struct MeshKey: Hashable, Sendable {
    public let geometry: Geometry
    public let levels: Int
}

/// Persistent across frames. A changed transform or paint can reuse geometry.
public struct MeshCache: Sendable {
    private var entries: [MeshKey: Mesh] = [:]
    fileprivate var used: Set<MeshKey> = []
    public init() {}
    public var count: Int { entries.count }
    fileprivate mutating func resolve(_ key: MeshKey) throws -> Mesh {
        used.insert(key)
        if let existing = entries[key] { return existing }
        let m = try key.geometry.mesh().subdivided(levels: key.levels)
        entries[key] = m
        return m
    }
    fileprivate mutating func trim() {
        if used.count != entries.count { entries = entries.filter { used.contains($0.key) } }
        used.removeAll(keepingCapacity: true)
    }
}

public struct Instance: Sendable {
    public var path: String
    public var basis: Basis
    public var key: MeshKey
    public var mesh: Mesh
    public var material: Material
}

public struct Lamp: Sendable {
    public var light: Light
    public var position: Vector3
    /// World direction towards the source for a directional light.
    public var sun: Vector3
}

public struct Frame: Sendable {
    public var camera: Camera
    public var background: Vector3
    public var environment: EnvironmentMap?
    public var objects: [Instance] = []
    public var lights: [Lamp] = []
    public var triangleCount: Int { objects.reduce(0) { $0 + $1.mesh.triangleCount } }

    public init(_ scene: Scene) throws {
        var cache = MeshCache()
        try self.init(scene, cache: &cache)
    }

    public init(_ scene: Scene, cache: inout MeshCache) throws {
        try scene.validate()
        camera = scene.camera
        background = scene.background
        environment = scene.environment
        defer { cache.trim() }
        func visit(_ nodes: [Node], _ prefix: String, _ parent: Basis) throws {
            for node in nodes where !node.hidden {
                let path = prefix + node.id
                let basis = parent.appending(node.transform)
                guard basis.origin.finite, basis.determinant.isFinite, basis.determinant != 0 else {
                    throw SceneError.invalidNode(path)
                }
                if let light = node.light {
                    lights.append(Lamp(light: light, position: basis.origin, sun: basis.y.normalized()))
                }
                if let geometry = node.geometry {
                    let key = MeshKey(geometry: geometry, levels: node.subdivision)
                    let mesh = try cache.resolve(key)
                    objects.append(
                        Instance(path: path, basis: basis, key: key, mesh: mesh, material: node.material))
                }
                try visit(node.children, path + "/", basis)
            }
        }
        try visit(scene.roots, "", Basis())
    }
}

public struct Ray: Sendable {
    public var origin: Vector3
    public var direction: Vector3
    public init(_ origin: Vector3, _ direction: Vector3) {
        self.origin = origin
        self.direction = direction.normalized()
    }
    public func at(_ t: Float) -> Vector3 { origin + direction * t }
}

extension Camera {
    /// Viewport coordinates are fractions from the top left.
    public func ray(at uv: Point2, aspect: Float) -> Ray {
        let h = tan(verticalFOV * 0.5)
        let d = forward + right * ((2 * uv.x - 1) * aspect * h) + vertical * ((1 - 2 * uv.y) * h)
        return Ray(eye, d)
    }
    public func project(_ point: Vector3, aspect: Float) -> Point2? {
        let v = point - eye
        let z = dot(forward, v)
        if z <= 0 { return nil }
        let scale = 0.5 / (z * tan(verticalFOV * 0.5))
        return Point2(0.5 + dot(v, right) * scale / aspect, 0.5 - dot(v, vertical) * scale)
    }
}
