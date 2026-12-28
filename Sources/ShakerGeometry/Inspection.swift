/// Exact-position welding joins UV seams and split normals for edge counts.
/// An edge audit does not detect intersecting surfaces or coincident solids.
public struct MeshReport: Codable, Sendable {
    public var vertices: Int
    public var triangles: Int
    public var bounds: Bounds
    public var degenerateTriangles = 0
    public var boundaryEdges = 0
    public var nonManifoldEdges = 0
    public var mismatchedWinding = 0
    public var surfaceArea = 0.0
    public var signedVolume = 0.0
    public var closedAndOriented: Bool {
        degenerateTriangles == 0 && boundaryEdges == 0 && nonManifoldEdges == 0 && mismatchedWinding == 0
    }
}

struct Edge: Hashable {
    let a: Int
    let b: Int
    init(_ x: Int, _ y: Int) {
        a = min(x, y)
        b = max(x, y)
    }
}

extension Mesh {
    public func inspect() -> MeshReport {
        var report = MeshReport(vertices: vertices.count, triangles: triangleCount, bounds: bounds)
        var points: [Vector3: Int] = [:]
        var ids: [Int] = []
        for v in vertices {
            if let id = points[v.position] {
                ids.append(id)
            } else {
                let id = points.count
                points[v.position] = id
                ids.append(id)
            }
        }
        var edges: [Edge: (count: Int, orientation: Int)] = [:]
        let origin = bounds.center
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = Int(indices[i])
            let b = Int(indices[i + 1])
            let c = Int(indices[i + 2])
            let p = vertices[a].position
            let q = vertices[b].position
            let r = vertices[c].position
            let twiceArea = cross(q - p, r - p)
            if twiceArea.lengthSquared == 0 {
                report.degenerateTriangles += 1
                continue
            }
            report.surfaceArea += Double(twiceArea.length) / 2
            report.signedVolume += Double(dot(p - origin, twiceArea)) / 6
            for (x, y) in [(ids[a], ids[b]), (ids[b], ids[c]), (ids[c], ids[a])] {
                let edge = Edge(x, y)
                edges[edge, default: (0, 0)].count += 1
                edges[edge, default: (0, 0)].orientation += x < y ? 1 : -1
            }
        }
        for e in edges.values {
            if e.count == 1 {
                report.boundaryEdges += 1
            } else if e.count > 2 {
                report.nonManifoldEdges += 1
            } else if e.orientation != 0 {
                report.mismatchedWinding += 1
            }
        }
        return report
    }
}
