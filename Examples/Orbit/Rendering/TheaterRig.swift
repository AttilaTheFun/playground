import Foundation
import ShakerGeometry
import ShakerScene
import ShakerWorld

/// The camera is presentation state. Freezing, orbiting or flying it through
/// an existing take cannot affect the direction recorded by the controller.
struct TheaterRig: Equatable {
    var yaw: Float = 0
    var tilt: Float = 0.24
    var distance: Float = 5.6
    var offset: Vector3 = .zero
    var detached = false
    var directed = false

    func camera(_ state: Flight, aspect: Float) -> Camera {
        if detached { return frame(state, aspect: aspect) }
        if directed { return CinematicCamera.shot(state: state, aspect: aspect) }
        return FollowCamera.shot(state, aspect: aspect, intro: 0, pitch: 0, time: state.localTime)
    }

    mutating func rotate(_ dx: Float, _ dy: Float) {
        guard dx.isFinite, dy.isFinite else { return }
        detached = true
        yaw = (yaw - dx * 0.009).truncatingRemainder(dividingBy: .pi * 2)
        tilt = max(-1.43, min(1.43, tilt + 0.006 * dy))
    }

    mutating func zoom(_ factor: Float) {
        guard factor > 0, factor.isFinite else { return }
        detached = true
        distance = min(66, max(1.3, distance * factor))
    }

    /// Move parallel to the camera plane. Keep an explicit offset from the
    /// explorer so scrubbing follows the action even in a detached shot.
    mutating func fly(_ delta: SIMD2<Float>, around flight: Flight) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        detached = true
        let view = frame(flight, aspect: 1)
        offset += (view.right * delta.x + view.vertical * delta.y) * (0.0018 * distance)
        offset = offset.normalized() * min(offset.length, 100)
    }

    func frame(_ flight: Flight, aspect: Float) -> Camera {
        let up = flight.up
        let forward = Quaternion(axis: up, radians: yaw).rotate(flight.forward)
        let focus = flight.position + up * 0.76 + offset
        let ray = up * sin(tilt) - forward * cos(tilt)
        let eye = focus + ray * distance
        return Camera(eye: eye, target: focus, up: up, verticalFOV: aspect < 0.84 ? 1.18 : 0.91)
    }
}

struct TheaterClock {
    private var accumulator: Double = 0
    var speed = 1.0
    mutating func steps(elapsed: Double) -> Int {
        guard speed.isFinite, elapsed.isFinite, elapsed > 0 else { return 0 }
        accumulator += min(0.1, elapsed) * min(4, max(0, speed)) * Double(Flight.tickRate)
        let ticks = Int(accumulator + 1e-8)
        accumulator -= Double(ticks)
        return ticks
    }
}
