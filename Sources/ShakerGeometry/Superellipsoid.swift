import Foundation

extension Mesh {
    /// Project a gridded cube onto |x|^p + |y|^p + |z|^p = 1.
    /// Computing shared directions from the same integers makes edge positions
    /// identical across UV islands, even for anisotropic cushions.
    public static func superellipsoid(size: Vector3, exponent: Float = 4, steps: Int = 12) throws -> Mesh {
        guard size.finite, size.x > 0, size.y > 0, size.z > 0,
            (1.1...32).contains(exponent), (2...256).contains(steps), steps.isMultiple(of: 2)
        else { throw MeshError.invalidDimensions }
        var builder = MeshBuilder()
        let half = size * 0.5
        for axis in 0..<3 {
            let u = (axis + 1) % 3
            let v = (axis + 2) % 3
            for sign: Float in [-1, 1] {
                let start = builder.vertices.count
                for row in 0...steps {
                    for col in 0...steps {
                        var d = Vector3.zero
                        d[axis] = sign
                        d[u] = sign * Float(col * 2 - steps) / Float(steps)
                        d[v] = Float(row * 2 - steps) / Float(steps)
                        let power = Vector3(
                            pow(abs(d.x), exponent), pow(abs(d.y), exponent), pow(abs(d.z), exponent))
                        let point = d * half / pow(power.x + power.y + power.z, 1 / exponent)
                        var gradient = Vector3.zero
                        for i in 0..<3 where d[i] != 0 { gradient[i] = power[i] / d[i] / half[i] }
                        let uv = Point2(Float(col), Float(row)) / Float(steps)
                        builder.vertices.append(Vertex(point, normal: gradient.normalized(), uv: uv))
                        if col > 0 && row > 0 {
                            let k = start + row * (steps + 1) + col
                            builder.quad(k - steps - 2, k - steps - 1, k, k - 1)
                        }
                    }
                }
            }
        }
        return try builder.finish()
    }
}
