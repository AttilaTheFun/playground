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
        guard dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else { return }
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
        guard delta.x.isFinite, delta.y.isFinite, delta != .zero else { return }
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

struct MovieCapture {
    private let start: Int
    private(set) var end: Int
    private var deadline: Double?

    init(_ clip: ClosedRange<Int>) {
        start = clip.lowerBound
        end = clip.upperBound
    }

    mutating func finish(at tick: Int) {
        // Finish can arrive before the first draw. Allow one 30 fps
        // packet, or the rest of the selection if it is even shorter.
        end = min(end, max(tick, start + Flight.tickRate / 30))
    }

    mutating func fadeTimedOut(at now: Double) -> Bool {
        if let deadline { return now >= deadline }
        // The web queue holds at most 200 ms. Give it time to drain even
        // on a slow frame, without depending on the audio clock advancing.
        deadline = now + 1
        return false
    }
}

struct TheaterClock {
    private var accumulator: Double = 0
    private var needsMovieFrame = true
    var speed = 1.0

    static func clip(playhead: Int, duration: Int) -> ClosedRange<Int> {
        let minute = 60 * Flight.tickRate
        if playhead == duration { return max(0, duration - minute)...duration }
        return playhead...min(duration, playhead + minute)
    }

    mutating func steps(from previous: Double, to now: Double, remaining: Int, recording: Bool = false) -> Int {
        // The web recorder starts between draws. Present the selected frame
        // before advancing, even when a single step would finish the movie.
        if recording && needsMovieFrame {
            needsMovieFrame = false
            return 0
        }
        guard speed.isFinite, speed > 0, previous.isFinite, now.isFinite, now > previous, remaining > 0 else { return 0 }
        // Match SimulationClock at the 100 ms stall limit. At large uptimes
        // rounding down every other 10 Hz interval would slowly lose ticks.
        let rate = min(4, speed) * Double(Flight.tickRate)
        let precision = max(previous.ulp, now.ulp) * rate
        let tolerance = precision < 0.5 ? max(1e-8, precision) : 1e-8
        let elapsed = (now - previous) * rate
        let limit = rate / 10
        accumulator += elapsed >= limit - tolerance ? limit : elapsed
        let ticks = Int(accumulator + tolerance)
        accumulator -= Double(ticks)
        return min(remaining, ticks)
    }
}
