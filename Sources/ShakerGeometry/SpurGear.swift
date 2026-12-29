import Foundation

/// A hollow, straight-cut wheel in the XY plane. The first tooth faces +X.
/// All dimensions use the same units. Mating gears have equal modules and
/// their center distance equals the sum of the pitch radii.
public struct SpurGear: Hashable, Codable, Sendable {
    public var teeth: Int
    public var module: Float
    public var boreRadius: Float
    public var thickness: Float

    public init(teeth: Int, module: Float, boreRadius: Float, thickness: Float) {
        self.teeth = teeth
        self.module = module
        self.boreRadius = boreRadius
        self.thickness = thickness
    }
    public var pitchRadius: Float { Float(teeth) * module / 2 }
    public var rootRadius: Float { pitchRadius - 1.25 * module }
    public var outsideRadius: Float { pitchRadius + module }

    // Sample both involute flanks about each tooth center. Leave a little
    // backlash and taper the relief from the base circle down to the root.
    func profile() throws -> [(Point2, Point2)] {
        guard (12...512).contains(teeth), module.isFinite, module > 0,
            thickness.isFinite, thickness > 0, boreRadius > 0,
            boreRadius < rootRadius, outsideRadius.isFinite
        else { throw MeshError.invalidDimensions }
        let pressure: Float = .pi / 9
        let base = pitchRadius * cos(pressure)
        func parameter(_ radius: Float) -> Float {
            let u = radius / base
            return max(0, u * u - 1).squareRoot()
        }
        let start = parameter(rootRadius)
        let end = parameter(outsideRadius)
        let half = Float.pi * 0.47 / Float(teeth) + tan(pressure) - pressure
        var flank: [(angle: Float, radius: Float)] = []
        if rootRadius < base {
            flank.append((half + 0.12 / Float(teeth), rootRadius))
        }
        for step in 0...4 {
            let t = start + (end - start) * (Float(step) / 4)
            flank.append((half - (t - atan(t)), base * (1 + t * t).squareRoot()))
        }
        var points: [(Point2, Point2)] = []
        for i in 0..<teeth {
            let angle = 2 * Float.pi * Float(i) / Float(teeth)
            func append(_ offset: Float, _ radius: Float) {
                let direction = Point2(cos(angle + offset), sin(angle + offset))
                points.append((direction * boreRadius, direction * radius))
            }
            for p in flank { append(-p.angle, p.radius) }
            for p in flank.reversed() { append(p.angle, p.radius) }
        }
        return points
    }

    public func mesh() throws -> Mesh {
        let points = try profile()
        let z = thickness / 2
        var m = MeshBuilder()
        // Join corresponding inner and outer samples directly. This takes
        // linear time and preserves the through-hole at the center.
        for (a, b) in points {
            for s: Float in [-1, 1] {
                for p in [a, b] {
                    let uv = p / (outsideRadius * 2) + Point2(repeating: 0.5)
                    m.vertices.append(Vertex(Vector3(p, z * s), normal: [0, 0, s], uv: uv))
                }
            }
        }
        for i in points.indices {
            let j = (i + 1) % points.count
            let k = i * 4
            let l = j * 4
            m.quad(k, l, l + 1, k + 1)
            m.quad(k + 2, k + 3, l + 3, l + 2)
            func wall(_ a: Point2, _ b: Point2, inner: Bool) {
                let flat = Vector3(b.y - a.y, a.x - b.x, 0).normalized()
                let first = m.vertices.count
                for (point, index) in [(a, inner ? i + 1 : i), (b, inner ? i : i + 1)] {
                    let normal = inner ? -Vector3(point, 0).normalized() : flat
                    let u = Float(index) / Float(points.count)
                    m.vertices.append(Vertex(Vector3(point, -z), normal: normal, uv: [u, 0]))
                    m.vertices.append(Vertex(Vector3(point, z), normal: normal, uv: [u, 1]))
                }
                m.quad(first, first + 2, first + 3, first + 1)
            }
            wall(points[i].1, points[j].1, inner: false)
            wall(points[j].0, points[i].0, inner: true)
        }
        return try m.finish()
    }
}
