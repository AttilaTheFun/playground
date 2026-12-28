import Foundation

extension Mesh {
    /// Box with circular edge fillets and spherical corners. Only the bevel
    /// regions get extra rows, leaving each flat face a single quad.
    public static func box(size: Vector3, bevel: Float = 0, steps: Int = 3) throws -> Mesh {
        let half = size / 2
        guard half.finite, bevel >= 0, bevel < min(half.x, half.y, half.z),
            (1...64).contains(steps)
        else { throw MeshError.invalidDimensions }
        let inner = half - Vector3(repeating: bevel)
        func cuts(_ i: Int) -> [Float] {
            if bevel == 0 { return [-half[i], half[i]] }
            var result: [Float] = []
            for j in 0...steps { result.append(inner[i] + bevel * Float(j) / Float(steps)) }
            result[steps] = half[i]
            return result.reversed().map { -$0 } + result
        }
        var m = MeshBuilder()
        for axis in 0..<3 {
            let u = (axis + 1) % 3
            let v = (axis + 2) % 3
            let xs = cuts(u)
            let ys = cuts(v)
            for sign: Float in [-1, 1] {
                let start = m.vertices.count
                for (j, y) in ys.enumerated() {
                    for (i, x) in xs.enumerated() {
                        var p = Vector3.zero
                        var n = Vector3.zero
                        p[axis] = sign * half[axis]
                        p[u] = sign * x
                        p[v] = y
                        n[axis] = sign
                        if bevel > 0 {
                            var center = p
                            for k in 0..<3 { center[k] = min(inner[k], max(-inner[k], p[k])) }
                            n = (p - center).normalized()
                            p = center + n * bevel
                        }
                        let uv = Point2(x / size[u] + 0.5, y / size[v] + 0.5)
                        m.vertices.append(Vertex(p, normal: n, uv: uv))
                        if i > 0 && j > 0 {
                            let k = start + j * xs.count + i
                            m.quad(k - xs.count - 1, k - xs.count, k, k - 1)
                        }
                    }
                }
            }
        }
        return try m.finish()
    }

    public static func cylinder(radius: Float, height: Float, segments: Int = 48) throws -> Mesh {
        guard height > 0 else { throw MeshError.invalidDimensions }
        return try lathe(
            profile: [[0, -height / 2], [radius, -height / 2], [radius, height / 2], [0, height / 2]],
            segments: segments, smooth: false)
    }

    public static func sphere(radius: Float, segments: Int = 48, rings: Int = 24) throws -> Mesh {
        guard radius > 0, (2...1024).contains(rings) else { throw MeshError.invalidDimensions }
        var profile = [Point2(0, -radius)]
        for i in 1..<rings {
            let angle = Float.pi * (Float(i) / Float(rings) - 0.5)
            profile.append(Point2(radius * cos(angle), radius * sin(angle)))
        }
        profile.append(Point2(0, radius))
        return try lathe(profile: profile, segments: segments)
    }

    public static func torus(radius: Float, tube: Float, segments: Int = 64, sides: Int = 16) throws -> Mesh {
        guard radius > tube, tube > 0, (3...512).contains(sides) else { throw MeshError.invalidDimensions }
        var profile: [Point2] = []
        for i in 0...sides {
            let angle = 2 * Float.pi * Float(i % sides) / Float(sides)
            profile.append(Point2(radius + tube * cos(angle), tube * sin(angle)))
        }
        return try lathe(profile: profile, segments: segments)
    }

    /// Rotate a (radius, height) contour about Y. Trace the outside from
    /// bottom to top. Endpoints on the axis form caps without collapsed faces.
    public static func lathe(profile: [Point2], segments: Int = 48, smooth: Bool = true) throws -> Mesh {
        guard (3...2048).contains(segments), profile.count >= 2,
            profile.count <= 1_000_000 / (segments + 1)
        else { throw MeshError.invalidDimensions }
        guard profile.allSatisfy({ $0.x >= 0 && $0.x.isFinite && $0.y.isFinite }),
            profile.dropFirst().dropLast().allSatisfy({ $0.x > 0 })
        else { throw MeshError.invalidProfile }
        let last = profile.count - 1
        let closed = profile[0] == profile[last]
        var normals: [Point2] = []
        var distance: [Float] = [0]
        for i in 0..<last {
            let delta = profile[i + 1] - profile[i]
            let length = (delta.x * delta.x + delta.y * delta.y).squareRoot()
            guard length.isFinite, length > 0, max(profile[i].x, profile[i + 1].x) > 0 else {
                throw MeshError.invalidProfile
            }
            normals.append(Point2(delta.y, -delta.x) / length)
            distance.append(distance[i] + length)
        }
        var m = MeshBuilder()
        var radial: [Vector3] = []
        for i in 0...segments {
            let angle = 2 * Float.pi * Float(i % segments) / Float(segments)
            radial.append([cos(angle), 0, -sin(angle)])
        }
        func ring(_ j: Int, edge: Int) -> Int {
            let start = m.vertices.count
            let p = profile[j]
            var n = normals[edge]
            if smooth {
                if closed || (j > 0 && j < last) {
                    n = normals[(j + last - 1) % last] + normals[j % last]
                } else if p.x == 0 {
                    n = [0, j == 0 ? -1 : 1]
                }
            }
            let v = distance[j] / distance[last]
            for i in 0...segments {
                let normal = (radial[i] * n.x + Vector3(0, n.y, 0)).normalized()
                let uv = Point2(Float(i) / Float(segments), v)
                m.vertices.append(Vertex(radial[i] * p.x + Vector3(0, p.y, 0), normal: normal, uv: uv))
            }
            return start
        }
        var lower = ring(0, edge: 0)
        for j in 0..<last {
            if !smooth && j > 0 { lower = ring(j, edge: j) }
            let upper = ring(j + 1, edge: j)
            for i in 0..<segments {
                let a = lower + i
                let b = upper + i
                if profile[j].x != 0 { m.triangle(a, a + 1, b + 1) }
                if profile[j + 1].x != 0 { m.triangle(a, b + 1, b) }
            }
            lower = upper
        }
        return try m.finish()
    }
}
