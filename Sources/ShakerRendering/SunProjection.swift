import ShakerGeometry
import ShakerScene

/// A stable orthographic projection for the first visible sun. A moving
/// camera leaves the atlas unchanged. Higher depth is closer to the light.
public struct SunProjection: Sendable {
    public let lightIndex: Int
    public let center: Vector3
    public let right: Vector3
    public let up: Vector3
    public let towardSun: Vector3
    public let width: Float
    public let depth: Float

    public init?(_ frame: Frame) {
        guard let index = frame.lights.firstIndex(where: { $0.light.kind == .sun && $0.light.intensity > 0 }),
            !frame.objects.isEmpty
        else { return nil }
        let z = frame.lights[index].sun
        let x = cross(abs(z.y) > 0.95 ? Vector3(0, 0, 1) : Vector3(0, 1, 0), z).normalized()
        let y = cross(z, x)
        var bounds: Bounds?
        var local: [MeshKey: Bounds] = [:]
        for object in frame.objects {
            let box = local[object.key] ?? object.mesh.bounds
            local[object.key] = box
            for mask in 0..<8 {
                let corner = Vector3(
                    mask & 1 == 0 ? box.minimum.x : box.maximum.x,
                    mask & 2 == 0 ? box.minimum.y : box.maximum.y,
                    mask & 4 == 0 ? box.minimum.z : box.maximum.z)
                let p = object.basis.point(corner)
                let q = Vector3(dot(p, x), dot(p, y), dot(p, z))
                if bounds == nil { bounds = Bounds(q) } else { bounds?.include(q) }
            }
        }
        guard let box = bounds, box.size.finite, box.center.finite else { return nil }
        let c = box.center
        lightIndex = index
        center = x * c.x + y * c.y + z * c.z
        right = x
        up = y
        towardSun = z
        width = max(0.0001, box.size.x, box.size.y) * 1.02
        depth = max(width * 0.01, box.size.z) * 1.02
        guard center.finite, width.isFinite, depth.isFinite else { return nil }
    }

    public func project(_ point: Vector3) -> Vector3 {
        let p = point - center
        return Vector3(2 * dot(p, right) / width, 2 * dot(p, up) / width, 0.5 + dot(p, towardSun) / depth)
    }
}
