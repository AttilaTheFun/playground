import Foundation

extension Mesh {
    /// A sealed angular slice of a revolved solid. Using integer divisions of
    /// the original mesh keeps shared cuts coincident, including the seam.
    public static func sector(section: [Point2], start: Int, count: Int, divisions: Int) throws -> Mesh {
        guard (3...2048).contains(divisions), (1..<divisions).contains(count),
            (0..<divisions).contains(start), (3...512).contains(section.count),
            section.count * (count + 1) <= 300_000,
            section.allSatisfy({ $0.x >= 0 })
        else { throw MeshError.invalidDimensions }

        // The extrusion triangulator canonicalizes the loop winding. The
        // first two sets of vertices are the negative and positive Z caps.
        let cut = try extrude(section, depth: 1)
        let n = section.count
        let contour = cut.vertices.prefix(n).map { Point2($0.position.x, $0.position.y) }
        var m = MeshBuilder()
        var directions: [Vector3] = []
        for i in 0...count {
            let angle = 2 * Float.pi * Float((start + i) % divisions) / Float(divisions)
            directions.append([cos(angle), 0, -sin(angle)])
        }
        func position(_ r: Vector3, _ p: Point2) -> Vector3 { r * p.x + Vector3(0, p.y, 0) }
        for edge in 0..<n {
            let a = contour[edge]
            let b = contour[(edge + 1) % n]
            if a.x == 0 && b.x == 0 { continue }
            let delta = b - a
            for i in 0...count {
                let r = directions[i]
                let normal = (r * delta.y - Vector3(0, delta.x, 0)).normalized()
                let u = Float(start + i) / Float(divisions)
                let k = m.vertices.count
                m.vertices.append(Vertex(position(r, a), normal: normal, uv: [u, Float(edge) / Float(n)]))
                m.vertices.append(Vertex(position(r, b), normal: normal, uv: [u, Float(edge + 1) / Float(n)]))
                if i > 0 {
                    if a.x > 0 { m.triangle(k - 2, k, k + 1) }
                    if b.x > 0 { m.triangle(k - 2, k + 1, k - 1) }
                }
            }
        }
        let offset = m.vertices.count
        for side in 0..<2 {
            let r = directions[side == 0 ? count : 0]
            let normal = Vector3(-r.z, 0, r.x) * (side == 0 ? -1 : 1)
            for i in 0..<n {
                m.vertices.append(Vertex(position(r, contour[i]), normal: normal, uv: cut.vertices[i].uv))
            }
        }
        // The first 2*(n-2) triangles cover the two cuts, before side walls.
        for i in stride(from: 0, to: 6 * (n - 2), by: 3) {
            m.triangle(
                offset + Int(cut.indices[i]), offset + Int(cut.indices[i + 1]), offset + Int(cut.indices[i + 2]))
        }
        return try m.finish()
    }
}
