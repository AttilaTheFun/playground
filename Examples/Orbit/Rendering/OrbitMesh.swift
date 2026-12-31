import Foundation
import ShakerGeometry

@inlinable func tint(_ rgb: Int) -> Vector3 {
    Vector3(Float((rgb >> 16) & 255), Float((rgb >> 8) & 255), Float(rgb & 255)) / 255
}

/// Positions and normals are local to the draw. The last component of
/// the sRGB tint blends from the material response to unlit emission.
struct OrbitMesh {
    var data: [SIMD4<Float>] = []
    var count: Int { data.count / 3 }

    mutating func vertex(_ p: Vector3, _ n: Vector3, _ color: Vector3, glow: Float = 0) {
        data.append(SIMD4(p, 1))
        data.append(SIMD4(n, 0))
        data.append(SIMD4(color, glow))
    }

    mutating func tri(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ color: Vector3, glow: Float = 0) {
        let normal = cross(b - a, c - a).normalized(or: [0, 1, 0])
        vertex(a, normal, color, glow: glow)
        vertex(b, normal, color, glow: glow)
        vertex(c, normal, color, glow: glow)
    }

    mutating func quad(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ d: Vector3, _ color: Vector3, glow: Float = 0) {
        tri(a, b, c, color, glow: glow)
        tri(a, c, d, color, glow: glow)
    }

    mutating func sphere(_ p: Vector3, _ radii: Vector3, _ color: Vector3,
                         sides: Int = 12, rings: Int = 8, glow: Float = 0) {
        guard sides > 2, rings > 1 else { return }
        let radial = (0..<sides).map { i -> Vector3 in
            let a = Float(i) * 2 * .pi / Float(sides)
            return [cos(a), 0, sin(a)]
        }
        let inverse = Vector3(1 / max(1e-6, radii.x), 1 / max(1e-6, radii.y), 1 / max(1e-6, radii.z))
        func ring(_ i: Int) -> [(Vector3, Vector3)] {
            let a = Float(i) * .pi / Float(rings) - .pi * 0.5
            let r: Float = (i == 0 || i == rings) ? 0 : cos(a)
            let y = Vector3(0, sin(a), 0)
            return radial.map {
                let u = y + r * $0
                return (p + radii * u, (u * inverse).normalized(or: u))
            }
        }
        var lower = ring(0)
        for i in 1...rings {
            let upper = ring(i)
            for j in 0..<sides {
                let k = (j + 1) % sides
                if i < rings {
                    vertex(lower[j].0, lower[j].1, color, glow: glow)
                    vertex(upper[j].0, upper[j].1, color, glow: glow)
                    vertex(upper[k].0, upper[k].1, color, glow: glow)
                }
                if i > 1 {
                    vertex(lower[j].0, lower[j].1, color, glow: glow)
                    vertex(upper[k].0, upper[k].1, color, glow: glow)
                    vertex(lower[k].0, lower[k].1, color, glow: glow)
                }
            }
            lower = upper
        }
    }

    mutating func tube(_ a: Vector3, _ b: Vector3, _ startRadius: Float, _ endRadius: Float,
                       _ color: Vector3, sides: Int = 8, glow: Float = 0) {
        guard sides > 2, a != b else { return }
        let axis = (b - a).normalized()
        let x = cross(axis, abs(axis.y) < 0.95 ? [0, 1, 0] : [0, 0, 1]).normalized()
        let y = cross(axis, x)
        var previous = x
        for i in 1...sides {
            let theta = Float(i) * 2 * .pi / Float(sides)
            let radial = i == sides ? x : x * cos(theta) + y * sin(theta)
            let p = a + startRadius * previous
            let q = a + startRadius * radial
            let r = b + endRadius * radial
            let s = b + endRadius * previous
            if startRadius > 0 {
                tri(a, q, p, color, glow: glow)
                tri(p, q, r, color, glow: glow)
            }
            if endRadius > 0 {
                tri(p, r, s, color, glow: glow)
                tri(b, s, r, color, glow: glow)
            }
            previous = radial
        }
    }
}
