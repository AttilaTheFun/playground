import Foundation
import ShakerGeometry

extension Flight {
    var eclipseDistance: Float { (position - planet(.eclipse).center).length }
    var eclipseIntensity: Float {
        let well = planet(.eclipse)
        return Self.smooth((15 - eclipseDistance) / (15 - well.radius))
    }

    /// Pick a near miss on the far side of the well. Short predictions
    /// only select the launch velocity. The real jump remains ballistic.
    func sling(inherited: Vector3) -> (velocity: Vector3, duration: Float, normal: Vector3) {
        let hole = planet(.eclipse)
        let home = planet(.meadow)
        let departure = planet(.chime)
        let drift = position - departure.beacon
        let relative = inherited - departure.surfaceVelocity(at: position)
        let seed = Vector3(-5.6 - 0.4 * drift.x, 2.8, 9.8 - 0.27 * drift.z) - relative
        let aim = Vector3(0.63, 0.48, 0.62).normalized()
        let h: Float = 1 / 16

        struct Shot {
            var speed: Vector3
            var normal: Vector3
            var time: Float
            var cost: Float
        }
        func trial(_ boost: Vector3) -> Shot {
            var point = position
            let lift = max(0, 0.95 - dot(boost + inherited, normal))
            let launch = boost + normal * lift
            var v = launch + inherited
            var result = Shot(speed: launch, normal: aim, time: 4, cost: .infinity)
            var acceleration = gravity(at: position)
            var closest: Float = 100
            for index in 0..<80 {
                let t = Float(index + 1) * h
                point += v * h + acceleration * (h * h * 0.5)
                var a = Vector3.zero
                for world in planets { a += world.acceleration(at: point - world.velocity * t) }
                v += (acceleration + a) * (h * 0.5)
                acceleration = a
                if (point - departure.center - departure.velocity * t).length < departure.radius { break }
                closest = min(closest, (point - hole.center).length)
                if closest < hole.radius + 0.45 { break }
                let offset = point - home.center - home.velocity * t
                let d = offset.length
                if d < 16 {
                    let miss = max(0, d - home.radius)
                    let clearance = closest - (hole.radius + 2.1)
                    let cost = (offset - aim * home.radius).lengthSquared
                        + 12 * clearance * clearance + 15 * miss * miss
                    if cost < result.cost {
                        result = Shot(speed: launch, normal: offset.normalized(or: aim), time: t, cost: cost)
                    }
                    if d <= home.radius { break }
                }
            }
            return result
        }

        var best = trial(seed)
        for x: Float in [-1, 0, 1] {
            for y: Float in [-1.5, 0, 1.5] {
                for z: Float in [-0.8, 0, 0.8] {
                    let shot = trial(seed + [x, y, z])
                    if shot.cost < best.cost { best = shot }
                }
            }
        }
        if best.cost > 45 {
            for x: Float in [-2, 0, 2] {
                for y: Float in [-2, 0, 2] {
                    for z: Float in [-1.6, 0, 1.6] {
                        let shot = trial(seed + [x, y, z])
                        if shot.cost < best.cost { best = shot }
                    }
                }
            }
        }
        for step: Float in [0.45, 0.19, 0.08] {
            let base = best.speed
            for axis in 0..<3 {
                for direction: Float in [-1, 1] {
                    var v = base
                    v[axis] += step * direction
                    let shot = trial(v)
                    if shot.cost < best.cost { best = shot }
                }
            }
        }
        return (best.speed, best.time, best.normal)
    }
}
