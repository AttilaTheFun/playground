import Foundation
import ShakerGeometry
import ShakerScene

public enum ModelReadError: Error, CustomStringConvertible {
    case invalid, unsupported, budget
    public var description: String {
        switch self {
        case .invalid: "Invalid model. Check the file and triangle data."
        case .unsupported: "Choose an uncompressed static GLB with triangle geometry or an STL."
        case .budget: "Model exceeds the import limits of 64 MiB or 250,000 triangles."
        }
    }
}

public enum ModelFile {
    /// STL has no unit tag. By default treat CAD coordinates as millimetres.
    public static func stl(_ data: Data, metresPerUnit: Float = 0.001) throws -> Node {
        try readSTL(data, metresPerUnit: metresPerUnit).model
    }

    public static func readSTL(_ data: Data, metresPerUnit: Float = 0.001) throws -> (model: Node, skipped: Int) {
        guard data.count <= 64 * 1024 * 1024 else { throw ModelReadError.budget }
        guard metresPerUnit.isFinite && metresPerUnit > 0 else { throw ModelReadError.invalid }
        var vertices = [Vertex]()
        var skipped = 0
        func triangle(_ a: Vector3, _ b: Vector3, _ c: Vector3) throws {
            guard vertices.count / 3 + skipped < 250_000 else { throw ModelReadError.budget }
            guard a.finite, b.finite, c.finite else { throw ModelReadError.invalid }
            let area = cross(b - a, c - a)
            guard area.finite else { throw ModelReadError.invalid }
            if area == .zero {
                skipped += 1
                return
            }
            let normal = area.normalized()
            guard normal.lengthSquared > 0.99 else { throw ModelReadError.invalid }
            for p in [a,b,c] { vertices.append(Vertex(p * metresPerUnit, normal: normal)) }
        }
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func word(_ i: Int) -> UInt32 {
                UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self))
            }
            if data.count >= 84 && (data.count - 84) % 50 == 0 && word(80) == (data.count - 84) / 50 {
                guard word(80) <= 250_000 else { throw ModelReadError.budget }
                func point(_ i: Int) -> Vector3 {
                    [Float(bitPattern: word(i)), Float(bitPattern: word(i + 4)), Float(bitPattern: word(i + 8))]
                }
                for i in stride(from: 84, to: data.count, by: 50) {
                    guard point(i).finite else { throw ModelReadError.invalid }
                    try triangle(point(i + 12), point(i + 24), point(i + 36))
                }
            } else {
                // Parse one line at a time so a large whitespace-only input
                // cannot allocate millions of temporary substrings.
                var state = 0
                var face = [Vector3]()
                var start = 0
                for i in 0...bytes.count where i == bytes.count || bytes[i] == 10 || bytes[i] == 13 {
                    guard i - start <= 4096 else { throw ModelReadError.invalid }
                    let line = String(decoding: bytes[start..<i], as: UTF8.self)
                    start = i + 1
                    let parts = line.split(whereSeparator: { $0.isWhitespace })
                    guard let first = parts.first else { continue }
                    switch (state, first) {
                    case (0, "solid"): state = 1
                    case (1, "facet") where parts.count == 5 && parts[1] == "normal":
                        guard parts.dropFirst(2).allSatisfy({ Float($0)?.isFinite == true }) else {
                            throw ModelReadError.invalid
                        }
                        state = 2
                    case (2, "outer") where parts.count == 2 && parts[1] == "loop": state = 3
                    case (3, "vertex") where parts.count == 4 && face.count < 3:
                        guard let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3])
                        else { throw ModelReadError.invalid }
                        face.append([x,y,z])
                    case (3, "endloop") where face.count == 3:
                        try triangle(face[0], face[1], face[2])
                        face.removeAll(keepingCapacity: true)
                        state = 4
                    case (4, "endfacet"): state = 1
                    case (1, "endsolid"): state = 0
                    default: throw ModelReadError.invalid
                    }
                }
                guard state == 0 else { throw ModelReadError.invalid }
            }
        }
        guard !vertices.isEmpty else { throw ModelReadError.invalid }
        let mesh = try Mesh(vertices: vertices, indices: vertices.indices.map { UInt32($0) })
        return (try Node("model", name: "STL model", geometry: .triangles(TriangleData(mesh))), skipped)
    }
}
