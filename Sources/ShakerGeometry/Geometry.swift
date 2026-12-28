import Foundation

public typealias Point2 = SIMD2<Float>
public typealias Vector3 = SIMD3<Float>

@inlinable public func dot(_ a: Vector3, _ b: Vector3) -> Float {
    a.x * b.x + a.y * b.y + a.z * b.z
}

@inlinable public func cross(_ a: Vector3, _ b: Vector3) -> Vector3 {
    Vector3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

extension SIMD3 where Scalar == Float {
    @inlinable public var lengthSquared: Float { dot(self, self) }
    @inlinable public var length: Float { lengthSquared.squareRoot() }
    @inlinable public var finite: Bool { x.isFinite && y.isFinite && z.isFinite }
    @inlinable public func normalized(or fallback: Self = .zero) -> Self {
        let n = length
        return n > 0 && n.isFinite ? self / n : fallback
    }
}

/// Right handed. +Y is up. Angles are radians and dimensions are metres.
public struct Quaternion: Hashable, Codable, Sendable {
    public var vector: Vector3
    public var scalar: Float

    public static let identity = Quaternion(vector: .zero, scalar: 1)

    private init(vector: Vector3, scalar: Float) {
        self.vector = vector
        self.scalar = scalar
    }

    public init(axis: Vector3, radians: Float) {
        self.init(vector: axis.normalized() * sin(radians / 2), scalar: cos(radians / 2))
        if axis.lengthSquared == 0 { self = .identity }
    }

    public init(from a: Vector3, to b: Vector3) {
        let v = a.normalized()
        let w = b.normalized()
        let d = dot(v, w)
        if d < -0.999999 {
            self.init(axis: cross(v, abs(v.x) < 0.9 ? [1, 0, 0] : [0, 1, 0]), radians: .pi)
        } else {
            self.init(vector: cross(v, w), scalar: 1 + d)
            self = normalized
        }
    }

    public var normalized: Self {
        let length = (vector.lengthSquared + scalar * scalar).squareRoot()
        guard length > 0 else { return .identity }
        return Self(vector: vector / length, scalar: scalar / length)
    }

    public var inverse: Self { Self(vector: -vector, scalar: scalar) }

    public static func * (lhs: Self, rhs: Self) -> Self {
        let v = lhs.scalar * rhs.vector + rhs.scalar * lhs.vector + cross(lhs.vector, rhs.vector)
        return Self(vector: v, scalar: lhs.scalar * rhs.scalar - dot(lhs.vector, rhs.vector)).normalized
    }

    public func rotate(_ p: Vector3) -> Vector3 {
        let t = 2 * cross(vector, p)
        return p + scalar * t + cross(vector, t)
    }
}

public struct Transform: Hashable, Codable, Sendable {
    public var position: Vector3
    public var rotation: Quaternion
    public var scale: Vector3

    public init(position: Vector3 = .zero, rotation: Quaternion = .identity, scale: Vector3 = .one) {
        self.position = position
        self.rotation = rotation
        self.scale = scale
    }
    public static let identity = Transform()
    public var invertible: Bool {
        position.finite && rotation.vector.finite && rotation.scalar.isFinite && scale.finite && scale.x != 0
            && scale.y != 0 && scale.z != 0
    }
    public func point(_ p: Vector3) -> Vector3 { position + rotation.rotate(scale * p) }
    public func direction(_ v: Vector3) -> Vector3 { rotation.rotate(scale * v) }
    public func normal(_ n: Vector3) -> Vector3 { rotation.rotate(n / scale).normalized() }
    public func localPoint(_ p: Vector3) -> Vector3 { rotation.inverse.rotate(p - position) / scale }
    public func localDirection(_ d: Vector3) -> Vector3 { rotation.inverse.rotate(d) / scale }
}

public struct Bounds: Equatable, Codable, Sendable {
    public private(set) var minimum: Vector3
    public private(set) var maximum: Vector3
    public var center: Vector3 { (minimum + maximum) * 0.5 }
    public var size: Vector3 { maximum - minimum }

    public init(_ point: Vector3) {
        minimum = point
        maximum = point
    }

    public mutating func include(_ p: Vector3) {
        for i in 0..<3 {
            minimum[i] = min(minimum[i], p[i])
            maximum[i] = max(maximum[i], p[i])
        }
    }
}

public struct Vertex: Hashable, Codable, Sendable {
    public var position: Vector3
    public var normal: Vector3
    public var uv: Point2

    public init(_ position: Vector3, normal: Vector3, uv: Point2 = .zero) {
        self.position = position
        self.normal = normal
        self.uv = uv
    }
}

public enum MeshError: Error, Equatable, Sendable {
    case invalidDimensions, invalidProfile, invalidPolygon, invalidTopology, budgetExceeded
}

/// Counterclockwise triangles. Separate vertices at UV seams and hard edges.
public struct Mesh: Equatable, Sendable {
    public private(set) var vertices: [Vertex]
    public private(set) var indices: [UInt32]

    public init(vertices: [Vertex], indices: [UInt32]) throws {
        guard !indices.isEmpty, indices.count.isMultiple(of: 3),
            indices.allSatisfy({ Int($0) < vertices.count }),
            vertices.allSatisfy({
                $0.position.finite && $0.normal.finite && abs($0.normal.lengthSquared - 1) < 0.001
                    && $0.uv.x.isFinite && $0.uv.y.isFinite
            })
        else { throw MeshError.invalidTopology }
        self.vertices = vertices
        self.indices = indices
    }

    public var triangleCount: Int { indices.count / 3 }

    public var bounds: Bounds {
        var result = Bounds(vertices[0].position)
        for vertex in vertices { result.include(vertex.position) }
        return result
    }

    public func transformed(by transform: Transform) throws -> Mesh {
        guard transform.invertible else { throw MeshError.invalidDimensions }
        var faces = indices
        let scale = transform.scale
        if scale.x * scale.y * scale.z < 0 {
            for i in stride(from: 0, to: faces.count, by: 3) { faces.swapAt(i + 1, i + 2) }
        }
        return try Mesh(
            vertices: vertices.map {
                Vertex(transform.point($0.position), normal: transform.normal($0.normal), uv: $0.uv)
            }, indices: faces)
    }
}

struct MeshBuilder {
    var vertices: [Vertex] = []
    var indices: [UInt32] = []

    mutating func triangle(_ a: Int, _ b: Int, _ c: Int) {
        indices.append(UInt32(a))
        indices.append(UInt32(b))
        indices.append(UInt32(c))
    }

    mutating func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        triangle(a, b, c)
        triangle(a, c, d)
    }

    func finish() throws -> Mesh { try Mesh(vertices: vertices, indices: indices) }
}
