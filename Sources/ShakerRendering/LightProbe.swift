import Foundation
import ShakerGeometry
import ShakerScene

/// The same linear radiance atlas feeds the offline renderer and Metal.
/// Four spans are packed consecutively, each with a 2:1 aspect ratio.
/// The last contains normalized cosine-weighted irradiance.
public struct LightProbe: Sendable {
    public let atlas: [SIMD4<Float>]
    public let yaw: Float
    public let intensity: Float
    public init(_ map: EnvironmentMap) throws {
        guard map.isValid else { throw SceneError.invalidDocument }
        yaw = map.yaw.remainder(dividingBy: 2 * .pi)
        intensity = map.intensity
        var texels: [SIMD4<Float>] = []
        texels.reserveCapacity(32768 + 2048 + 128 + 128)
        let bytes = Array(map.rgbe)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let rgb = EnvironmentMap.decode(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
            texels.append(SIMD4(rgb, 0))
        }
        // Sum in solid angle, accounting for the shrinking polar texels.
        func reduce(offset: Int, width: Int) {
            for y in 0..<(width / 8) {
                let weights = (0..<4).map { sin((Float(y * 4 + $0) + 0.5) * Float.pi / Float(width / 2)) }
                let norm = 4 * weights.reduce(0, +)
                for x in 0..<(width / 4) {
                    var color = SIMD4<Float>.zero
                    for j in 0..<4 {
                        let start = offset + (4 * y + j) * width + 4 * x
                        for i in 0..<4 { color += texels[start + i] * weights[j] }
                    }
                    texels.append(color / norm)
                }
            }
        }
        reduce(offset: 0, width: 256)
        reduce(offset: 32768, width: 64)
        var directions: [Vector3] = []
        var area: [Float] = []
        for i in 0..<128 {
            let phi = (Float(i % 16) + 0.5) * Float.pi / 8 - .pi
            let theta = (Float(i / 16) + 0.5) * Float.pi / 8
            directions.append([sin(phi) * sin(theta), cos(theta), cos(phi) * sin(theta)])
            area.append(sin(theta))
        }
        for normal in directions {
            var color = SIMD4<Float>.zero
            var total: Float = 0
            for j in directions.indices {
                let w = max(0, dot(directions[j], normal)) * area[j]
                total += w
                color += texels[34816 + j] * w
            }
            texels.append(color / total)
        }
        atlas = texels
    }

    private func sample(_ d: Vector3, offset: Int, width: Int) -> Vector3 {
        let longitude = d.x == 0 && d.z == 0 ? 0 : atan2(d.x, d.z)
        let u = (longitude - yaw) / (2 * Float.pi) + 0.5
        let v = acos(max(-1, min(1, d.y))) / Float.pi
        let x = (u - floor(u)) * Float(width) - 0.5
        let y = max(0, min(Float(width / 2 - 1), v * Float(width / 2) - 0.5))
        let first = (Int(floor(x)) + width) % width
        let second = (first + 1) % width
        let tx = x - floor(x)
        let ty = y - floor(y)
        func row(_ j: Int) -> SIMD4<Float> {
            let start = offset + j * width
            return atlas[start + first] * (1 - tx) + atlas[start + second] * tx
        }
        let c = (row(Int(y)) * (1 - ty) + row(min(Int(y) + 1, width / 2 - 1)) * ty) * intensity
        return [c.x, c.y, c.z]
    }

    public func diffuse(_ normal: Vector3) -> Vector3 {
        sample(normal, offset: 34944, width: 16)
    }
    public func radiance(_ direction: Vector3, roughness: Float = 0) -> Vector3 {
        let t = min(1, max(0, roughness)) * 3
        if t == 0 { return sample(direction, offset: 0, width: 256) }
        if t < 1 {
            return sample(direction, offset: 0, width: 256) * (1 - t) + sample(direction, offset: 32768, width: 64)
                * t
        }
        if t < 2 {
            return sample(direction, offset: 32768, width: 64) * (2 - t) + sample(
                direction, offset: 34816, width: 16) * (t - 1)
        }
        return sample(direction, offset: 34816, width: 16) * (3 - t) + diffuse(direction) * (t - 2)
    }
}
