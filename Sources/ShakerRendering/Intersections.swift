import ShakerGeometry
import ShakerScene

public struct Hit: Sendable {
    public let index: Int
    public let distance: Float
    public let position: Vector3
    public let normal: Vector3
    public let geometricNormal: Vector3
    public let local: Vector3
    public let uv: Point2
}

private struct Triangle: Sendable {
    let a: Int
    let b: Int
    let c: Int
    let object: Int
    let center: Vector3
}

private struct Cell: Sendable {
    var low: Vector3
    var high: Vector3
    var range: Range<Int>
    var next: Int
    var leaf: Bool
}

/// A linear bounding volume hierarchy for picking and headless rendering.
/// Cells are in preorder. A miss skips the entire subtree without a stack.
public struct RayIndex: Sendable {
    private var positions: [Vector3] = []
    private var triangles: [Triangle] = []
    private var cells: [Cell] = []
    private var bases: [Int] = []
    public let frame: Frame

    public init(_ frame: Frame) throws {
        self.frame = frame
        guard frame.triangleCount <= 4_000_000 else { throw SceneError.budgetExceeded }
        triangles.reserveCapacity(frame.triangleCount)
        for (index, item) in frame.objects.enumerated() {
            let base = positions.count
            bases.append(base)
            for vertex in item.mesh.vertices {
                let p = item.basis.point(vertex.position)
                guard p.finite else { throw SceneError.invalidNode(item.path) }
                positions.append(p)
            }
            let faces = item.mesh.indices
            for i in stride(from: 0, to: faces.count, by: 3) {
                let a = base + Int(faces[i])
                let b = base + Int(faces[i + 1])
                let c = base + Int(faces[i + 2])
                let center = (positions[a] + positions[b] + positions[c]) / 3
                triangles.append(Triangle(a: a, b: b, c: c, object: index, center: center))
            }
        }
        if !triangles.isEmpty { build(0..<triangles.count, depth: 0) }
    }

    private mutating func build(_ range: Range<Int>, depth: Int) {
        let i = cells.count
        var low = Vector3(repeating: .infinity)
        var high = -low
        var l = low
        var h = high
        for j in range {
            let t = triangles[j]
            let a = positions[t.a]
            let b = positions[t.b]
            let c = positions[t.c]
            for k in 0..<3 {
                low[k] = min(low[k], a[k], b[k], c[k])
                high[k] = max(high[k], a[k], b[k], c[k])
                l[k] = min(l[k], t.center[k])
                h[k] = max(h[k], t.center[k])
            }
        }
        let pad = Vector3(repeating: Float(0.000001))
        cells.append(Cell(low: low - pad, high: high + pad, range: range, next: i + 1, leaf: true))
        guard range.count > 6, depth < 48 else { return }
        let s = h - l
        var axis = s.y > s.x ? 1 : 0
        if s.z > s[axis] { axis = 2 }
        let middle = (h[axis] + l[axis]) / 2
        var split = range.lowerBound
        for j in range where triangles[j].center[axis] < middle {
            triangles.swapAt(j, split)
            split += 1
        }
        if split == range.lowerBound || split == range.upperBound { split = range.lowerBound + range.count / 2 }
        build(range.lowerBound..<split, depth: depth + 1)
        build(split..<range.upperBound, depth: depth + 1)
        cells[i].leaf = false
        cells[i].next = cells.count
    }

    private struct Intersection {
        let index: Int
        let distance: Float
        let u: Float
        let v: Float
    }

    private func intersect(_ ray: Ray, limit: Float, any: Bool) -> Intersection? {
        let o = ray.origin
        let d = ray.direction
        var inverse = Vector3.zero
        for k in 0..<3 { inverse[k] = d[k] == 0 ? Float.greatestFiniteMagnitude : 1 / d[k] }
        var nearest = limit
        var result: Intersection?
        var cursor = 0
        while cursor < cells.count {
            let cell = cells[cursor]
            let a = (cell.low - o) * inverse
            let b = (cell.high - o) * inverse
            let near = max(max(min(a.x, b.x), min(a.y, b.y)), max(0, min(a.z, b.z)))
            let far = min(min(max(a.x, b.x), max(a.y, b.y)), min(nearest, max(a.z, b.z)))
            if far < near {
                cursor = cell.next
                continue
            }
            cursor += 1
            if !cell.leaf { continue }
            for i in cell.range {
                let t = triangles[i]
                let p = positions[t.a]
                let e = positions[t.b] - p
                let f = positions[t.c] - p
                let h = cross(d, f)
                let det = dot(e, h)
                if abs(det) < 1e-13 { continue }
                let off = o - p
                let u = dot(off, h) / det
                if u < 0 || u > 1 { continue }
                let q = cross(off, e)
                let v = dot(d, q) / det
                if v < 0 || u + v > 1 { continue }
                let distance = dot(f, q) / det
                if distance > 0.000001 && distance < nearest {
                    nearest = distance
                    result = Intersection(index: i, distance: distance, u: u, v: v)
                    if any { return result }
                }
            }
        }
        return result
    }

    public func obstructed(_ ray: Ray, distance: Float = .infinity) -> Bool {
        intersect(ray, limit: distance, any: true) != nil
    }

    public func firstHit(_ ray: Ray, distance: Float = .infinity) -> Hit? {
        guard let hit = intersect(ray, limit: distance, any: false) else { return nil }
        let t = triangles[hit.index]
        let index = t.object
        let item = frame.objects[index]
        let vertices = item.mesh.vertices
        let base = bases[index]
        let a = vertices[t.a - base]
        let b = vertices[t.b - base]
        let c = vertices[t.c - base]
        let u = hit.u
        let v = hit.v
        let w = 1 - u - v
        let localNormal = a.normal * w + b.normal * u + c.normal * v
        var face = cross(positions[t.b] - positions[t.a], positions[t.c] - positions[t.a]).normalized()
        if dot(face, ray.direction) > 0 { face = -face }
        var normal = item.basis.normal(localNormal)
        if dot(normal, face) < 0 { normal = -normal }
        if dot(normal, ray.direction) >= 0 { normal = face }
        let point = a.position * w + b.position * u + c.position * v
        let uv = a.uv * w + b.uv * u + c.uv * v
        return Hit(
            index: index, distance: hit.distance, position: ray.at(hit.distance), normal: normal,
            geometricNormal: face, local: point, uv: uv)
    }
}
