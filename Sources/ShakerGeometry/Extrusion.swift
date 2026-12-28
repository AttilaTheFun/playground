import Foundation

private func turn(_ a: Point2, _ b: Point2, _ c: Point2) -> Float {
    let u = b - a
    let v = c - a
    return u.x * v.y - u.y * v.x
}

private func intersects(_ a: Point2, _ b: Point2, _ c: Point2, _ d: Point2) -> Bool {
    for i in 0..<2 {
        if max(a[i], b[i]) < min(c[i], d[i]) || max(c[i], d[i]) < min(a[i], b[i]) { return false }
    }
    func opposite(_ x: Float, _ y: Float) -> Bool {
        x == 0 || y == 0 || (x < 0) != (y < 0)
    }
    return opposite(turn(a, b, c), turn(a, b, d)) && opposite(turn(c, d, a), turn(c, d, b))
}

extension Mesh {
    /// Center a prism along Z. The contour in XY can be concave and have
    /// either winding. Supply a single simple loop without repeating the start.
    public static func extrude(_ contour: [Point2], depth: Float) throws -> Mesh {
        let n = contour.count
        guard (3...2048).contains(n), depth.isFinite, depth > 0,
            contour.allSatisfy({ $0.x.isFinite && $0.y.isFinite })
        else { throw MeshError.invalidDimensions }
        var p = contour
        var area: Float = 0
        var low = p[0]
        var high = low
        var perimeter: Float = 0
        for i in 0..<n {
            let a = p[i]
            let b = p[(i + 1) % n]
            guard turn(a, b, p[(i + 2) % n]) != 0 else { throw MeshError.invalidPolygon }
            for j in p.indices where j > i + 1 && (j + 1) % n != i {
                guard !intersects(a, b, p[j], p[(j + 1) % n]) else { throw MeshError.invalidPolygon }
            }
            area += turn(.zero, a, b)
            for k in 0..<2 {
                low[k] = min(low[k], a[k])
                high[k] = max(high[k], a[k])
            }
            perimeter += Vector3(b - a, 0).length
        }
        guard area.isFinite, area != 0 else { throw MeshError.invalidPolygon }
        if area < 0 { p.reverse() }
        let z = depth / 2
        var m = MeshBuilder()
        for sign: Float in [-1, 1] {
            for point in p {
                let uv = (point - low) / (high - low)
                m.vertices.append(Vertex(Vector3(point, sign * z), normal: [0, 0, sign], uv: uv))
            }
        }
        // Clip ears one at a time. A vertex on the diagonal also invalidates
        // an ear, otherwise a split can leave a zero-area final triangle.
        var loop = Array(p.indices)
        while loop.count > 2 {
            let count = loop.count
            var removed = false
            for j in 0..<count {
                let a = loop[(j + count - 1) % count]
                let b = loop[j]
                let c = loop[(j + 1) % count]
                if turn(p[a], p[b], p[c]) <= 0 { continue }
                let occupied = loop.contains { k in
                    k != a && k != b && k != c && turn(p[a], p[b], p[k]) >= 0 && turn(p[b], p[c], p[k]) >= 0
                        && turn(p[c], p[a], p[k]) >= 0
                }
                if occupied { continue }
                m.triangle(a, c, b)
                m.triangle(a + n, b + n, c + n)
                loop.remove(at: j)
                removed = true
                break
            }
            if !removed { throw MeshError.invalidPolygon }
        }
        var distance: Float = 0
        for i in 0..<n {
            let a = p[i]
            let b = p[(i + 1) % n]
            let edge = b - a
            let normal = Vector3(edge.y, -edge.x, 0).normalized()
            let u0 = distance / perimeter
            distance += Vector3(edge, 0).length
            let u1 = distance / perimeter
            let k = m.vertices.count
            m.vertices.append(Vertex(Vector3(a, -z), normal: normal, uv: [u0, 0]))
            m.vertices.append(Vertex(Vector3(b, -z), normal: normal, uv: [u1, 0]))
            m.vertices.append(Vertex(Vector3(b, z), normal: normal, uv: [u1, 1]))
            m.vertices.append(Vertex(Vector3(a, z), normal: normal, uv: [u0, 1]))
            m.quad(k, k + 1, k + 2, k + 3)
        }
        return try m.finish()
    }

    /// Uniform Catmull–Rom interpolation with extrapolated end controls.
    public static func spline(_ controls: [Vector3], steps: Int = 8) throws -> [Vector3] {
        guard controls.count >= 2, (1...1024).contains(steps), controls.count <= 65536 / steps,
            controls.allSatisfy(\.finite)
        else { throw MeshError.invalidProfile }
        var points = [controls[0]]
        for i in 1..<controls.count {
            let a = controls[i - 1]
            let b = controls[i]
            let before = i > 1 ? controls[i - 2] : a + (a - b)
            let after = i + 1 < controls.count ? controls[i + 1] : b + (b - a)
            let m0 = (b - before) / 2
            let m1 = (after - a) / 2
            for j in 1..<steps {
                let t = Float(j) / Float(steps)
                let s = 1 - t
                let value = a + (b - a) * (t * t * (3 - 2 * t))
                points.append(value + m0 * (s * s * t) - m1 * (s * t * t))
            }
            points.append(b)
        }
        return points
    }

    /// Sweep a circular cross section along a polyline. Transport the frame
    /// along the tangent so a vertical span or inflection does not flip it.
    public static func tube(path: [Vector3], radius: Float, sides: Int = 12, capped: Bool = true) throws -> Mesh {
        guard radius.isFinite, radius > 0, (3...256).contains(sides),
            (2...1_000_000 / (sides + 1)).contains(path.count)
        else { throw MeshError.invalidDimensions }
        var tangents: [Vector3] = []
        var distances: [Float] = [0]
        for i in 1..<path.count {
            let d = path[i] - path[i - 1]
            guard d.length > 0, d.length.isFinite else { throw MeshError.invalidProfile }
            tangents.append(d.normalized())
            distances.append(distances[i - 1] + d.length)
        }
        let last = path.count - 1
        let loop = path[0] == path[last]
        guard distances[last].isFinite else { throw MeshError.invalidProfile }
        func direction(_ i: Int) -> Vector3 {
            let incoming = tangents[i == 0 ? (loop ? last - 1 : 0) : i - 1]
            let outgoing = tangents[i == last ? (loop ? 0 : last - 1) : i]
            return (incoming + outgoing).normalized()
        }
        let first = direction(0)
        var u = cross(first, abs(first.x) < 0.9 ? [1, 0, 0] : [0, 1, 0]).normalized()
        var previous = first
        var frames: [Vector3] = []
        for i in path.indices {
            let tangent = direction(i)
            guard tangent != .zero else { throw MeshError.invalidProfile }
            u = Quaternion(from: previous, to: tangent).rotate(u)
            u = cross(cross(tangent, u), tangent).normalized()
            previous = tangent
            frames.append(u)
        }
        // Parallel transport around a spatial loop can leave a net roll.
        // Distribute the correction by arc length and duplicate the first
        // frame exactly at the UV seam.
        let correction = loop ? atan2(dot(cross(u, frames[0]), first), dot(u, frames[0])) : 0
        var m = MeshBuilder()
        for i in path.indices {
            let tangent = direction(i)
            u = frames[i]
            if loop {
                u =
                    i == last
                    ? frames[0]
                    : Quaternion(axis: tangent, radians: correction * distances[i] / distances[last]).rotate(u)
            }
            let v = cross(tangent, u).normalized()
            let start = m.vertices.count
            for j in 0...sides {
                let angle = 2 * Float.pi * Float(j % sides) / Float(sides)
                let n = u * cos(angle) + v * sin(angle)
                let uv = Point2(Float(j) / Float(sides), distances[i] / distances[path.count - 1])
                m.vertices.append(Vertex(path[i] + n * radius, normal: n, uv: uv))
                if i > 0 && j > 0 {
                    let k = start + j
                    let lower = k - sides - 1
                    m.quad(lower - 1, lower, k, k - 1)
                }
            }
        }
        if capped && !loop {
            for end in [0, path.count - 1] {
                let normal = end == 0 ? -first : previous
                let start = m.vertices.count
                m.vertices.append(Vertex(path[end], normal: normal, uv: [0.5, 0.5]))
                for j in 0..<sides {
                    let p = m.vertices[end * (sides + 1) + j].position
                    let angle = 2 * Float.pi * Float(j) / Float(sides)
                    let uv = Point2(cos(angle), sin(angle)) * 0.5 + Point2(repeating: 0.5)
                    m.vertices.append(Vertex(p, normal: normal, uv: uv))
                    let a = start + 1 + j
                    let b = start + 1 + (j + 1) % sides
                    if end == 0 { m.triangle(start, b, a) } else { m.triangle(start, a, b) }
                }
            }
        }
        return try m.finish()
    }
}
