import Foundation
import ShakerGeometry

extension Flight {
    /// The rotating arch sometimes crosses the line from Ember to Chime.
    /// Test the nominal impulse first, then sample higher and wider launch
    /// vectors only if the previous one would strike the basalt.
    func clearArch(_ nominal: (velocity: Vector3, duration: Float, normal: Vector3),
                   inheriting inherited: Vector3) -> (velocity: Vector3, duration: Float, normal: Vector3) {
        let ember = planet(.ember)
        let chime = planet(.chime)
        let offset = chime.center - position
        let horizontal = Vector3(offset.x, 0, offset.z).normalized()
        let side = cross(horizontal, [0, 1, 0])
        let h: Float = 1 / 16
        // Share the sampled orbits across all candidate impulses. A linear
        // extrapolation of moving centers can miss on the longer high arcs.
        var future = planets
        let samples = (1...96).map { _ in
            for i in future.indices { future[i].advance(h) }
            return future
        }
        struct Shot {
            var velocity: Vector3
            var duration: Float
            var normal: Vector3
            var cost: Float = .infinity
            var blocked = false
        }

        func trial(_ launch: Vector3) -> Shot {
            var point = position
            var v = launch
            var result = Shot(velocity: v, duration: nominal.duration, normal: nominal.normal)
            guard dot(v, normal) > 0.6 else { return result }
            var acceleration = gravity(at: point)
            for (index, frame) in samples.enumerated() {
                let time = Float(index + 1) * h
                point += v * h + acceleration * (0.5 * h * h)
                var next = Vector3.zero
                for world in frame { next += world.acceleration(at: point) }
                v += (acceleration + next) * (0.5 * h)
                acceleration = next
                let body = frame[PlanetID.ember.rawValue]
                let from = point - body.center
                if from.length < ember.radius { break }
                if from.length < 13 {
                    let sample = EmberStrip(point: body.rotation.inverse.rotate(from))
                    let x = abs(sample.x)
                    let roof = FlightArch.roof(at: x, radius: ember.radius)
                    if x < 4.75 && (0.73...2.01).contains(sample.angle) && sample.radius < roof + 0.5 {
                        result.blocked = true
                        break
                    }
                }
                let relative = point - frame[PlanetID.chime.rawValue].center
                let distance = relative.length
                if distance < 13 {
                    let miss = max(0, distance - chime.radius)
                    let error = relative - nominal.normal * chime.radius
                    let cost = (miss == 0 ? 0 : 120 + 50 * miss * miss) + error.lengthSquared + time
                    if cost < result.cost {
                        result.cost = cost
                        result.normal = relative.normalized(or: nominal.normal)
                        result.duration = time
                    }
                    if distance <= chime.radius { break }
                }
            }
            return result
        }

        guard trial(nominal.velocity + inherited).blocked else { return nominal }
        var best = Shot(velocity: .zero, duration: 0, normal: nominal.normal)
        for lift: Float in [4.2, 6.1, 7.5, 8.6] {
            for speed: Float in [5.3, 6.6, 7.9, 9.2, 10.5] {
                for lateral: Float in [-4, -2, 0, 2, 4] {
                    let shot = trial(horizontal * speed + side * lateral + Vector3(0, lift, 0))
                    if !shot.blocked && shot.cost < best.cost { best = shot }
                }
            }
        }
        guard best.cost.isFinite else { return nominal }
        if best.cost > 120 {
            let center = best.velocity
            for x: Float in [-1.2, -0.6, 0, 0.6, 1.2] {
                for y: Float in [-1.2, -0.6, 0, 0.6, 1.2] {
                    for z: Float in [-1.2, -0.6, 0, 0.6, 1.2] {
                        let shot = trial(center + [x, y, z])
                        if !shot.blocked && shot.cost < best.cost { best = shot }
                    }
                }
            }
        }
        for step: Float in [0.6, 0.3, 0.14, 0.07] {
            let base = best.velocity
            for axis in 0..<3 {
                for direction: Float in [-1, 1] {
                    var candidate = base
                    candidate[axis] += step * direction
                    let shot = trial(candidate)
                    if !shot.blocked && shot.cost < best.cost { best = shot }
                }
            }
        }
        return (best.velocity - inherited, best.duration, best.normal)
    }
}
