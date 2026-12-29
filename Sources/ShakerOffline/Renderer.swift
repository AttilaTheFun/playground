import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerRendering
import ShakerScene

/// Camera and lighting samples come from a per-pixel stream, independent
/// of how many workers render the image or which tiles finish first.
struct Sampler {
    var state: UInt32
    mutating func uniform() -> Float {
        state = state &* 1_664_525 &+ 1_013_904_223
        var x = state
        x = (x ^ (x >> 16)) &* 0x7feb_352d
        x = (x ^ (x >> 15)) &* 0x846c_a68b
        return Float((x ^ (x >> 16)) >> 8) / 16_777_216
    }
    mutating func around(_ n: Vector3, cosine: Float) -> Vector3 {
        let u = cross(n, abs(n.y) < 0.95 ? [0, 1, 0] : [1, 0, 0]).normalized()
        let v = cross(n, u)
        let phi = 2 * Float.pi * uniform()
        let radius = max(0, 1 - cosine * cosine).squareRoot()
        return n * cosine + (u * cos(phi) + v * sin(phi)) * radius
    }
}

public struct RenderOptions: Sendable {
    public var width: Int
    public var height: Int
    public var samples: Int
    public var bounces: Int
    public var exposure: Float
    public var ambient: Float
    public var seed: UInt32
    public var workers: Int
    public var pathTrace: Bool

    public init(
        width: Int = 960, height: Int = 640, samples: Int = 4, bounces: Int = 1,
        exposure: Float = 1, ambient: Float = 0.35, seed: UInt32 = 0, workers: Int = 4, pathTrace: Bool = false
    ) {
        self.width = width
        self.height = height
        self.samples = samples
        self.bounces = bounces
        self.exposure = exposure
        self.ambient = ambient
        self.seed = seed
        self.workers = workers
        self.pathTrace = pathTrace
    }
}

private func power5(_ x: Float) -> Float {
    let xx = x * x
    return xx * xx * x
}
func fresnel(_ f0: Vector3, _ cosine: Float) -> Vector3 {
    f0 + (Vector3.one - f0) * power5(1 - min(1, max(0, cosine)))
}

func lighting(_ m: Surface, _ n: Vector3, _ v: Vector3, _ l: Vector3, _ f0: Vector3) -> Vector3 {
    let nl = max(0, dot(n, l))
    guard nl > 0 else { return .zero }
    let h = (l + v).normalized()
    let nv = max(0.0001, dot(n, v))
    let nh = max(0, min(1, dot(n, h)))
    let alpha = max(0.0025, m.roughness * m.roughness)
    let a2 = alpha * alpha
    let denom = nh * nh * (a2 - 1) + 1
    let distribution = a2 / (Float.pi * denom * denom)
    let gv = nl * (nv * nv * (1 - a2) + a2).squareRoot()
    let gl = nv * (nl * nl * (1 - a2) + a2).squareRoot()
    let visibility = 0.5 / max(0.00001, gv + gl)
    let f = fresnel(f0, dot(h, v))
    let specular = f * (distribution * visibility)
    let diffuse = (Vector3.one - f) * m.color * ((1 - m.metallic) / Float.pi)
    return (specular + diffuse) * nl
}

public struct Renderer: Sendable {
    public let index: RayIndex
    public let options: RenderOptions
    private let probe: LightProbe?
    let emitters: Emitters?
    public init(_ frame: Frame, options: RenderOptions = RenderOptions()) throws {
        guard (1...8192).contains(options.width), (1...8192).contains(options.height),
            (1...65536).contains(options.samples), (0...10).contains(options.bounces),
            options.exposure.isFinite, options.exposure >= 0, options.ambient.isFinite, options.ambient >= 0,
            (1...64).contains(options.workers), frame.camera.isValid
        else { throw MeshError.invalidDimensions }
        self.options = options
        probe = try frame.environment.map(LightProbe.init)
        index = try RayIndex(frame)
        emitters = options.pathTrace ? Emitters(frame) : nil
    }

    func sky(_ d: Vector3) -> Vector3 {
        if let probe { return probe.radiance(d) }
        let base = index.frame.background
        let high = Vector3(0.72, 0.83, 1.1)
        return base * (0.55 + 0.45 * max(0, d.y)) + high * (0.38 * max(0, d.y))
    }

    private func radiance(_ ray: Ray, depth: Int, rng: inout Sampler) -> Vector3 {
        guard let hit = index.firstHit(ray) else { return sky(ray.direction) }
        let v = -ray.direction
        let n = hit.normal
        let material = index.frame.objects[hit.index].material
        let surface = material.sample(at: hit.local, normal: n)
        let f0 = Vector3(repeating: 0.04) * (1 - surface.metallic) + surface.color * surface.metallic
        let bias = max(0.000008, hit.distance * 0.000003)
        let origin = hit.position + hit.geometricNormal * bias
        var result = surface.emission

        for lamp in index.frame.lights {
            let sun = lamp.light.kind == .sun
            let offset = lamp.position - origin
            let distance = sun ? Float.infinity : offset.length
            let dir = sun ? lamp.sun : offset.normalized()
            if dir == .zero { continue }
            let radius = lamp.light.radius
            let extent = sun ? radius : min(1, radius / max(distance, 0.001))
            let l =
                extent > 0 && options.samples > 1
                ? rng.around(dir, cosine: 1 - rng.uniform() * min(1, 0.5 * extent * extent)) : dir
            if dot(n, l) <= 0 || dot(hit.geometricNormal, l) <= 0 { continue }
            if index.obstructed(Ray(origin, l), distance: distance - bias) { continue }
            let atten = sun ? 1 : 1 / max(0.000001, offset.lengthSquared + radius * radius)
            let incident = lamp.light.color * (lamp.light.intensity * atten)
            result += lighting(surface, n, v, l, f0) * incident
        }
        let f = fresnel(f0, dot(n, v))
        let diffuse = surface.color * (Vector3.one - f) * (1 - surface.metallic)
        let reflect = n * (2 * dot(n, v)) - v
        if depth == 0 {
            if let probe {
                result += diffuse * probe.diffuse(n) + f * probe.radiance(reflect, roughness: surface.roughness)
            } else {
                let ambient = Vector3(0.88, 0.85, 0.82) * (0.6 + 0.4 * n.y)
                result += (diffuse * ambient + f * sky(reflect)) * options.ambient
            }
        } else {
            // One secondary ray per sample. Weight the two lobes by their
            // sampling probability. Rough reflections approximate the lobe
            // by broadening the mirror direction.
            let probability = min(0.95, max(0.05, max(f.x, f.y, f.z)))
            let chooseSpecular = rng.uniform() < probability
            let direction: Vector3
            let weight: Vector3
            if chooseSpecular {
                let r = surface.roughness * surface.roughness
                direction = rng.around(reflect.normalized(), cosine: 1 - r * r * rng.uniform())
                weight = f / probability
            } else {
                direction = rng.around(n, cosine: rng.uniform().squareRoot())
                weight = diffuse / (1 - probability)
            }
            if dot(direction, hit.geometricNormal) > 0 {
                let indirect = radiance(Ray(origin, direction), depth: depth - 1, rng: &rng)
                result += weight * indirect
            }
        }
        if surface.opacity < 1 && depth > 0 {
            let through = Ray(hit.position - hit.geometricNormal * bias, ray.direction)
            let background = radiance(through, depth: depth - 1, rng: &rng)
            return result * surface.opacity + background * (1 - surface.opacity)
        }
        return result
    }

    private func renderRows(_ rows: Range<Int>, camera: Camera) throws -> [UInt8] {
        let width = options.width
        let height = options.height
        let aspect = Float(width) / Float(height)
        let h = tan(camera.verticalFOV / 2)
        let u = camera.right * (aspect * h)
        let v = camera.vertical * h
        let forward = camera.forward
        let lens = camera.apertureRadius ?? 0
        let focus = camera.focusDistance ?? (camera.target - camera.eye).length
        let right = camera.right
        let vertical = camera.vertical
        var output: [UInt8] = []
        output.reserveCapacity(rows.count * width * 3)
        for y in rows {
            try Task.checkCancellation()
            for x in 0..<width {
                if options.samples >= 64 && x.isMultiple(of: 8) { try Task.checkCancellation() }
                var rng = Sampler(state: UInt32(y * width + x) &+ options.seed)
                var color = Vector3.zero
                let offset = rng.uniform()
                for s in 0..<options.samples {
                    let dx = options.samples == 1 ? 0.5 : (Float(s) + rng.uniform()) / Float(options.samples)
                    let phase = Float(s) * 0.61803399 + offset
                    let dy = options.samples == 1 ? 0.5 : phase - phase.rounded(.down)
                    let a = 2 * (Float(x) + dx) / Float(width) - 1
                    let b = 1 - 2 * (Float(y) + dy) / Float(height)
                    let direction = forward + u * a + v * b
                    let ray: Ray
                    if lens > 0 {
                        // All points on the lens aim at the same point on
                        // the plane perpendicular to the optical axis.
                        let radius = lens * rng.uniform().squareRoot()
                        let angle = 2 * Float.pi * rng.uniform()
                        let shift = right * (radius * cos(angle)) + vertical * (radius * sin(angle))
                        ray = Ray(camera.eye + shift, direction * focus - shift)
                    } else {
                        ray = Ray(camera.eye, direction)
                    }
                    if let emitters {
                        let value = pathRadiance(ray, emitters: emitters, rng: &rng)
                        if value.finite { color += value }
                    } else {
                        let value = radiance(ray, depth: options.bounces, rng: &rng)
                        for channel in 0..<3 { color[channel] += min(32, max(0, value[channel])) }
                    }
                }
                color *= options.exposure / Float(options.samples)
                for i in 0..<3 {
                    let c = min(100, color[i])
                    let film = (c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14)
                    let srgb = film <= 0.0031308 ? 12.92 * film : 1.055 * pow(film, 1 / 2.4) - 0.055
                    output.append(UInt8(min(255, max(0, srgb * 255 + 0.5))))
                }
            }
        }
        return output
    }

    /// Progress is monotone even when workers complete tiles out of order.
    /// The callback is serialized and runs at most once per whole percent.
    public func render(camera override: Camera? = nil, progress: (@Sendable (Int) async -> Void)? = nil)
        async throws -> Image
    {
        try Task.checkCancellation()
        let camera = override ?? index.frame.camera
        guard camera.isValid else { throw SceneError.invalidField("camera") }
        let width = options.width
        let height = options.height
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        try await withThrowingTaskGroup(of: (Range<Int>, [UInt8]).self) { group in
            #if os(WASI)
                let tile = options.pathTrace ? 1 : 8
            #else
                let tile = options.pathTrace ? 2 : 8
            #endif
            var start = 0
            var complete = 0
            var percent = 0
            func submit(_ y: Int) {
                let rows = y..<min(y + tile, height)
                group.addTask {
                    try Task.checkCancellation()
                    return (rows, try renderRows(rows, camera: camera))
                }
            }
            for _ in 0..<options.workers where start < height {
                submit(start)
                start += tile
            }
            for try await (rows, pixels) in group {
                let low = rows.lowerBound * width * 3
                rgb.replaceSubrange(low..<(low + pixels.count), with: pixels)
                complete += rows.count
                let next = complete * 100 / height
                if let progress, next > percent {
                    percent = next
                    await progress(percent)
                }
                try Task.checkCancellation()
                #if os(WASI)
                    // In a single-threaded host, yield to the browser between
                    // groups of scanlines so input and painting can proceed.
                    if options.pathTrace || (rows.lowerBound % 32 == 0 && width * height > 65_536) {
                        try await Task.sleep(nanoseconds: 1_000_000)
                    }
                #endif
                if start < height {
                    submit(start)
                    start += tile
                }
            }
        }
        try Task.checkCancellation()
        return Image(width: width, height: height, rgb: rgb)
    }
}
