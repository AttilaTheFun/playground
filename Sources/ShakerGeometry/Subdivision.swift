extension Mesh {
    /// Loop subdivision of a triangle surface. Geometry is welded by position,
    /// while UVs are interpolated on the original split edges.
    public func subdivided(levels: Int = 1) throws -> Mesh {
        guard (0...6).contains(levels), triangleCount <= 2_000_000 >> (2 * levels) else {
            throw MeshError.budgetExceeded
        }
        var result = self
        for _ in 0..<levels { result = try result.refined() }
        return result
    }

    private func refined() throws -> Mesh {
        var positions: [Vector3] = []
        var welded: [Vector3: Int] = [:]
        var ids: [Int] = []
        for v in vertices {
            if let id = welded[v.position] {
                ids.append(id)
            } else {
                let id = positions.count
                welded[v.position] = id
                positions.append(v.position)
                ids.append(id)
            }
        }
        var neighbors = [[Int]](repeating: [], count: positions.count)
        var boundaries = neighbors
        var edges: [Edge: Int] = [:]
        var ordered: [Edge] = []
        var opposites: [(Int, Int?)] = []
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = ids[Int(indices[i])]
            let b = ids[Int(indices[i + 1])]
            let c = ids[Int(indices[i + 2])]
            guard a != b && b != c && a != c else { throw MeshError.invalidTopology }
            for (x, y, z) in [(a, b, c), (b, c, a), (c, a, b)] {
                let key = Edge(x, y)
                if let index = edges[key] {
                    guard opposites[index].1 == nil else { throw MeshError.invalidTopology }
                    opposites[index].1 = z
                } else {
                    edges[key] = ordered.count
                    ordered.append(key)
                    opposites.append((z, nil))
                    neighbors[x].append(y)
                    neighbors[y].append(x)
                }
            }
        }
        var refined = positions
        for (index, edge) in ordered.enumerated() {
            let (a, b) = (edge.a, edge.b)
            let sum = positions[a] + positions[b]
            let (c, d) = opposites[index]
            if let d {
                refined.append(sum * 0.375 + (positions[c] + positions[d]) * 0.125)
            } else {
                refined.append(sum / 2)
                boundaries[a].append(b)
                boundaries[b].append(a)
            }
        }
        for i in positions.indices {
            let boundary = boundaries[i]
            if boundary.count == 2 {
                let sum = positions[boundary[0]] + positions[boundary[1]]
                refined[i] = positions[i] * 0.75 + sum * 0.125
            } else if !boundary.isEmpty {
                throw MeshError.invalidTopology
            } else if !neighbors[i].isEmpty {
                let n = Float(neighbors[i].count)
                let beta: Float = n == 3 ? 3 / 16 : 3 / (8 * n)
                var sum = Vector3.zero
                for j in neighbors[i] { sum += positions[j] }
                refined[i] = positions[i] * (1 - n * beta) + sum * beta
            }
        }
        var m = MeshBuilder()
        m.vertices = vertices
        for i in vertices.indices { m.vertices[i].position = refined[ids[i]] }
        var midpoints: [Edge: Int] = [:]
        func midpoint(_ a: Int, _ b: Int) throws -> Int {
            let edge = Edge(a, b)
            if let j = midpoints[edge] { return j }
            guard let slot = edges[Edge(ids[a], ids[b])] else { throw MeshError.invalidTopology }
            let id = positions.count + slot
            let index = m.vertices.count
            midpoints[edge] = index
            let uv = (vertices[a].uv + vertices[b].uv) * 0.5
            m.vertices.append(Vertex(refined[id], normal: .zero, uv: uv))
            ids.append(id)
            return index
        }
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = Int(indices[i])
            let b = Int(indices[i + 1])
            let c = Int(indices[i + 2])
            let u = try midpoint(a, b)
            let v = try midpoint(b, c)
            let w = try midpoint(c, a)
            m.triangle(a, u, w)
            m.triangle(u, b, v)
            m.triangle(w, v, c)
            m.triangle(u, v, w)
        }
        var normals = [Vector3](repeating: .zero, count: refined.count)
        for i in stride(from: 0, to: m.indices.count, by: 3) {
            let a = ids[Int(m.indices[i])]
            let b = ids[Int(m.indices[i + 1])]
            let c = ids[Int(m.indices[i + 2])]
            let n = cross(refined[b] - refined[a], refined[c] - refined[a])
            normals[a] += n
            normals[b] += n
            normals[c] += n
        }
        for i in m.vertices.indices {
            m.vertices[i].normal = normals[ids[i]].normalized(or: m.vertices[i].normal)
        }
        return try m.finish()
    }
}
