import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerRendering

/// Mixture of cosine-weighted diffuse and visible GGX microfacets.
/// The PDF includes both lobes whichever one supplied the sample.
private struct Scatter {
    let n: Vector3
    let v: Vector3
    let f0: Vector3
    let alpha: Float
    let nv: Float
    let specular: Float

    init(_ surface: Surface, normal: Vector3, view: Vector3) {
        n = normal
        v = view
        nv = max(0, min(1, dot(n, view)))
        alpha = max(0.0025, surface.roughness * surface.roughness)
        f0 = Vector3(repeating: 0.04) * (1 - surface.metallic) + surface.color * surface.metallic
        let f = fresnel(f0, nv)
        let diffuse = surface.color * (Vector3.one - f) * (1 - surface.metallic)
        let s = max(f.x, f.y, f.z)
        let d = max(diffuse.x, diffuse.y, diffuse.z)
        specular = d == 0 ? 1 : min(0.95, max(0.1, s / max(0.00001, s + d)))
    }

    func sample(_ rng: inout Sampler) -> Vector3 {
        if rng.uniform() >= specular { return rng.around(n, cosine: rng.uniform().squareRoot()) }
        // Spherical-cap construction of the GGX visible normal distribution
        // (Dupuy and Benyoub, 2023), in the frame of the surface normal.
        let stretched = ((v - n * nv) * alpha + n * nv).normalized(or: n)
        let cosine = 1 - rng.uniform() * (1 + min(1, dot(n, stretched)))
        let half = stretched + rng.around(n, cosine: cosine)
        let height = max(0, dot(n, half))
        let h = ((half - n * height) * alpha + n * height).normalized(or: n)
        return h * (2 * dot(v, h)) - v
    }

    func pdf(_ l: Vector3) -> Float {
        let nl = dot(n, l)
        guard nl > 0 else { return 0 }
        let h = (v + l).normalized()
        let nh = min(1, max(0, dot(n, h)))
        let a2 = alpha * alpha
        let term = nh * nh * (a2 - 1) + 1
        let distribution = a2 / (Float.pi * term * term)
        let divisor = 2 * (nv + (nv * nv * (1 - a2) + a2).squareRoot())
        return specular * distribution / divisor + (1 - specular) * nl / Float.pi
    }
}

private func mis(_ density: Float, _ other: Float) -> Float {
    guard other > 0 else { return 1 }
    let ratio = other / density
    return 1 / (1 + ratio * ratio)
}

extension Renderer {
    private func visibility(_ ray: Ray, distance: Float, transmit: Bool) -> Float {
        if !transmit { return index.obstructed(ray, distance: distance) ? 0 : 1 }
        var ray = ray
        var remaining = distance
        var value: Float = 1
        for _ in 0..<16 {
            guard let hit = index.firstHit(ray, distance: remaining) else { return value }
            value *= 1 - index.frame.objects[hit.index].material.base.opacity
            if value == 0 { return 0 }
            let offset = hit.distance + max(0.000008, hit.distance * 0.000003)
            remaining -= offset
            ray.origin = ray.at(offset)
        }
        return 0
    }

    /// Keep one random walk per camera sample. Alpha is surface coverage
    /// and each skipped layer continues along the same ray. No branching
    /// recursion through nested transparent geometry.
    func pathRadiance(_ cameraRay: Ray, emitters: Emitters, rng: inout Sampler) -> Vector3 {
        var ray = cameraRay
        var result = Vector3.zero
        var throughput = Vector3.one
        var previousPDF: Float = 0
        var previous = ray.origin
        var depth = 0
        var skips = 0
        while depth <= options.bounces {
            guard let hit = index.firstHit(ray) else {
                result += throughput * sky(ray.direction)
                break
            }
            let item = index.frame.objects[hit.index]
            let surface = item.material.sample(at: hit.local, normal: hit.normal)
            let bias = max(0.000008, hit.distance * 0.000003)
            if surface.opacity < 1 && rng.uniform() >= surface.opacity {
                guard skips < 16 else { break }
                skips += 1
                ray.origin = hit.position + ray.direction * bias
                continue
            }
            skips = 0
            let origin = hit.position + hit.geometricNormal * bias
            let n = hit.normal
            let v = -ray.direction
            let scatter = Scatter(surface, normal: n, view: v)
            if surface.emission != .zero {
                let competing = emitters.pdf(
                    hit.index, distance: (hit.position - previous).length,
                    cosine: abs(dot(hit.geometricNormal, v)))
                let weight = depth == 0 ? 1 : mis(previousPDF, competing)
                result += throughput * surface.emission * weight
            }

            func contribution(_ direction: Vector3, _ distance: Float, _ incident: Vector3) -> Vector3 {
                if dot(n, direction) <= 0 || dot(hit.geometricNormal, direction) <= 0 { return .zero }
                let t = visibility(Ray(origin, direction), distance: distance, transmit: emitters.hasTransmission)
                guard t > 0 else { return .zero }
                return lighting(surface, n, v, direction, scatter.f0) * incident * t
            }

            for lamp in index.frame.lights {
                let sun = lamp.light.kind == .sun
                let offset = lamp.position - origin
                let distance = sun ? Float.infinity : offset.length
                let dir = sun ? lamp.sun : offset.normalized()
                if dir == .zero { continue }
                let radius = lamp.light.radius
                let extent = sun ? radius : min(1, radius / max(distance, 0.001))
                let l =
                    extent > 0 ? rng.around(dir, cosine: 1 - rng.uniform() * min(1, 0.5 * extent * extent)) : dir
                let atten = sun ? 1 : 1 / max(0.000001, offset.lengthSquared + radius * radius)
                let energy = lamp.light.color * (lamp.light.intensity * atten)
                result += throughput * contribution(l, distance - bias, energy)
            }
            let last = depth == options.bounces
            if let light = emitters.draw(index.frame, from: origin, rng: &rng), light.distance > 2 * bias {
                let weight = last ? 1 : mis(light.pdf, scatter.pdf(light.direction))
                let incident = light.radiance * (weight / light.pdf)
                let distance = light.distance - max(bias, light.distance * 0.00001)
                result += throughput * contribution(light.direction, distance, incident)
            }
            if last { break }
            let direction = scatter.sample(&rng)
            guard dot(hit.geometricNormal, direction) > 0 else { break }
            let density = scatter.pdf(direction)
            guard density.isFinite, density > 0 else { break }
            throughput *= lighting(surface, n, v, direction, scatter.f0) / density
            guard throughput.finite, throughput != .zero else { break }
            previous = origin
            previousPDF = density
            ray = Ray(origin, direction)
            depth += 1
        }
        return result
    }
}
