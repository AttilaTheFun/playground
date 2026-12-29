import Foundation
import ShakerGeometry
import ShakerScene

public struct CameraKey: Codable, Equatable, Sendable {
    public var time: Float
    public var camera: Camera
    public init(_ time: Float, _ camera: Camera) {
        self.time = time
        self.camera = camera
    }
}

extension Camera {
    /// Rotation from a camera looking down local -Z with +Y up.
    public var orientation: Quaternion {
        let yaw = atan2(-forward.x, -forward.z)
        let elevation = atan2(forward.y, hypot(forward.x, forward.z))
        let align = Quaternion(axis: [0, 1, 0], radians: yaw) * Quaternion(axis: [1, 0, 0], radians: elevation)
        let rotated = align.rotate([0, 1, 0])
        let roll = atan2(dot(forward, cross(rotated, vertical)), dot(rotated, vertical))
        return Quaternion(axis: forward, radians: roll) * align
    }
}

private func turn(_ a: Quaternion, _ b: Quaternion, _ t: Float) -> Quaternion {
    let cosine = dot(a.vector, b.vector) + a.scalar * b.scalar
    let sign: Float = cosine < 0 ? -1 : 1
    let angle = acos(min(1, abs(cosine)))
    let x = angle < 0.001 ? 1 - t : sin((1 - t) * angle) / sin(angle)
    let y = angle < 0.001 ? t : sin(t * angle) / sin(angle)
    var result = a
    result.vector = a.vector * x + b.vector * (sign * y)
    result.scalar = a.scalar * x + b.scalar * (sign * y)
    return result.normalized
}

/// Interpolate the aim point, viewing distance and orientation separately.
/// An orbit can cross the opposite side of a subject without cutting through it.
public struct CameraTrack: Codable, Equatable, Sendable {
    public var keys: [CameraKey]
    public var interpolation: Track.Interpolation

    public init(_ keys: [CameraKey], interpolation: Track.Interpolation = .smooth) {
        self.keys = keys
        self.interpolation = interpolation
    }
    public func validate(duration: Float) throws {
        guard !keys.isEmpty, duration.isFinite, duration > 0 else { throw SceneError.invalidField("camera") }
        var previous: Float = -1
        for key in keys {
            guard key.time > previous, key.time >= 0, key.time <= duration, key.camera.isValid else {
                throw SceneError.invalidField("camera")
            }
            previous = key.time
        }
    }

    public func sample(at time: Float) throws -> Camera {
        guard time.isFinite, let first = keys.first, let last = keys.last else {
            throw SceneError.invalidField("camera")
        }
        if time <= first.time { return first.camera }
        if time >= last.time { return last.camera }
        var i = 0
        var j = keys.count - 1
        while i + 1 < j {
            let mid = (i + j) / 2
            if keys[mid].time <= time { i = mid } else { j = mid }
        }
        let a = keys[i].camera
        let b = keys[j].camera
        if interpolation == .hold || time == keys[i].time { return a }
        var t = (time - keys[i].time) / (keys[j].time - keys[i].time)
        if interpolation == .smooth { t = t * t * (3 - 2 * t) }
        func mix(_ x: Float, _ y: Float) -> Float { x * (1 - t) + y * t }
        let q = turn(a.orientation, b.orientation, t)
        let d0 = (a.eye - a.target).length
        let d1 = (b.eye - b.target).length
        let target = a.target * (1 - t) + b.target * t
        var camera = Camera(
            eye: target + q.rotate([0, 0, mix(d0, d1)]), target: target, up: q.rotate([0, 1, 0]),
            verticalFOV: mix(a.verticalFOV, b.verticalFOV))
        if a.apertureRadius != nil || b.apertureRadius != nil {
            camera.apertureRadius = mix(a.apertureRadius ?? 0, b.apertureRadius ?? 0)
        }
        if a.focusDistance != nil || b.focusDistance != nil {
            camera.focusDistance = mix(a.focusDistance ?? d0, b.focusDistance ?? d1)
        }
        guard camera.isValid else { throw SceneError.invalidField("camera") }
        return camera
    }
}
