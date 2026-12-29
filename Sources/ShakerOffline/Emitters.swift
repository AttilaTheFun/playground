import ShakerGeometry
import ShakerRendering

/// Area lights are ordinary meshes. A triangle's share of the distribution
/// is proportional to its world area times the luminance of its emission.
/// Store indices into Frame so a glowing mesh need not keep a second copy.
struct Emitters: Sendable {
    private struct Entry: Sendable {
        var object: Int
        var offset: Int
        var cumulative: Double
    }
    private var entries: [Entry] = []
    private var density: [Int: Float] = [:]
    private var total: Double = 0
    let hasTransmission: Bool

    init(_ frame: Frame) {
        hasTransmission = frame.objects.contains { $0.material.base.opacity < 1 }
        for (i, item) in frame.objects.enumerated() {
            let surface = item.material.base
            let power = dot(surface.emission, [0.2126, 0.7152, 0.0722]) * surface.opacity
            guard power > 0, power.isFinite else { continue }
            let start = total
            for j in stride(from: 0, to: item.mesh.indices.count, by: 3) {
                let (a, b, c) = Self.triangle(item, j)
                let area = 0.5 * cross(b - a, c - a).length
                guard area > 0, area.isFinite else { continue }
                total += Double(area) * Double(power)
                entries.append(Entry(object: i, offset: j, cumulative: total))
            }
            if total > start { density[i] = power }
        }
        if total > 0 {
            density = density.mapValues { Float(Double($0) / total) }
        }
    }

    private static func triangle(_ item: Instance, _ offset: Int) -> (Vector3, Vector3, Vector3) {
        func vertex(_ i: Int) -> Vector3 {
            item.basis.point(item.mesh.vertices[Int(item.mesh.indices[offset + i])].position)
        }
        return (vertex(0), vertex(1), vertex(2))
    }

    func pdf(_ object: Int, distance: Float, cosine: Float) -> Float {
        guard let d = density[object], cosine > 0 else { return 0 }
        return d * distance * distance / cosine
    }

    struct Sample {
        var radiance: Vector3
        var direction: Vector3
        var distance: Float
        var pdf: Float
    }

    func draw(_ frame: Frame, from origin: Vector3, rng: inout Sampler) -> Sample? {
        guard !entries.isEmpty else { return nil }
        let value = Double(rng.uniform()) * total
        var low = 0
        var high = entries.count
        while low < high {
            let mid = low + (high - low) / 2
            if entries[mid].cumulative <= value { low = mid + 1 } else { high = mid }
        }
        let entry = entries[min(low, entries.count - 1)]
        let item = frame.objects[entry.object]
        let (a, b, c) = Self.triangle(item, entry.offset)
        let u = rng.uniform().squareRoot()
        let v = u * rng.uniform()
        let point = a * (1 - u) + b * (u - v) + c * v
        let offset = point - origin
        let distance = offset.length
        guard distance > 0 else { return nil }
        let direction = offset / distance
        let normal = cross(b - a, c - a).normalized()
        let p = pdf(entry.object, distance: distance, cosine: abs(dot(normal, direction)))
        guard p.isFinite, p > 0 else { return nil }
        let surface = item.material.base
        return Sample(
            radiance: surface.emission * surface.opacity, direction: direction, distance: distance, pdf: p)
    }
}
