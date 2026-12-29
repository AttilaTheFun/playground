import Foundation
import ShakerGeometry

/// Portable triangle data for authored objects that are not procedural.
/// Eight little-endian Float32s per vertex (position, normal and UV), then
/// a separate UInt32 index stream. Codable stores both as base64, so a
/// detailed object can round-trip through a size-limited scene document.
public struct TriangleData: Hashable, Codable, Sendable {
    private let vertices: Data
    private let indices: Data

    public init(_ mesh: Mesh) throws {
        guard mesh.vertices.count <= 750_000, mesh.indices.count <= 750_000 else {
            throw MeshError.budgetExceeded
        }
        var data = Data(capacity: mesh.vertices.count * 32)
        for v in mesh.vertices {
            for f in [v.position.x, v.position.y, v.position.z, v.normal.x, v.normal.y, v.normal.z, v.uv.x, v.uv.y] {
                withUnsafeBytes(of: f.bitPattern.littleEndian) { data.append(contentsOf: $0) }
            }
        }
        vertices = data
        indices = mesh.indices.map(\.littleEndian).withUnsafeBytes { Data($0) }
    }

    func mesh() throws -> Mesh {
        guard vertices.count.isMultiple(of: 32), indices.count.isMultiple(of: 12),
              vertices.count <= 750_000 * 32, indices.count <= 750_000 * 4 else {
            throw MeshError.invalidTopology
        }
        let points = vertices.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Vertex] in
            func f(_ offset: Int) -> Float {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
            }
            return stride(from: 0, to: bytes.count, by: 32).map { i in
                Vertex([f(i), f(i + 4), f(i + 8)], normal: [f(i + 12), f(i + 16), f(i + 20)],
                       uv: [f(i + 24), f(i + 28)])
            }
        }
        let faces = try indices.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [UInt32] in
            try stride(from: 0, to: bytes.count, by: 4).map { i in
                let index = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self))
                guard index < points.count else { throw MeshError.invalidTopology }
                return index
            }
        }
        return try Mesh(vertices: points, indices: faces)
    }
}
