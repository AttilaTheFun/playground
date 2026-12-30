import Foundation
import ShakerGeometry
import ShakerScene
import ShakerWorld

/// A director's track for the standard widescreen flight. Sample the world
/// clock when seeking or exporting. Only the camera moves between shots.
enum CinematicCamera {
    private static let crane = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 9.3), Timed(1, at: 10.85), Timed(0, at: 12.75),
        Timed(0, at: 29.35), Timed(1, at: 30.92), Timed(0, at: 32.76),
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    private static let encounter = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 32.76), Timed(1, at: 33.98), Timed(1, at: 35.33), Timed(0, at: 36.56),
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    static func shot(state: Flight, aspect: Float) -> Camera {
        let follow = FollowCamera.shot(state, aspect: aspect, intro: 0, pitch: 0, time: state.localTime)
        let width = Curve.smooth(aspect, from: 1.08, to: 1.56)
        guard width > 0 else { return follow }
        let pilot = state.position + state.up * 0.78
        let t = state.time
        if state.won {
            return sunrise(state, follow, pilot: pilot, width: width)
        }
        if t < 3.15 {
            // Start at visor height, sweep over the wildflowers and let the
            // pilot lead the camera away from the hill on the first jump.
            let ascent = Curve.smooth(t / 2.72)
            let angle = 2.56 - 2.49 * ascent
            let offset = state.right * sin(angle) - state.forward * cos(angle)
            let eye = pilot + offset * (2.24 + ascent * 2.06) + state.up * (0.29 + 1.25 * ascent)
            let target = pilot + cross(pilot - eye, state.up).normalized() * 0.37
            let lens = Camera(eye: eye, target: target, up: state.up, verticalFOV: 0.86 + 0.12 * ascent)
            return move(follow, lens, around: pilot, amount: width * Curve.smooth(t, from: 3.15, to: 1.65))
        }
        if let lift = crane?.value(at: t), lift > 0 {
            // Reveal the pearl in the lagoon and, later, the turning clock
            // face beneath the pilot. Both moves turn around the local up.
            let tide = t < 20
            let body = state.planet(tide ? .tide : .chime)
            let nearby = Curve.smooth((pilot - body.beacon).length, from: 9, to: 4)
            let sweep = (t - (tide ? 10.85 : 30.92)) * 0.48
            let behind = Quaternion(axis: state.up, radians: sweep).rotate(-state.forward)
            let eye = pilot + (tide ? 5.1 : 7.15) * state.up + 2.48 * behind
            let focus = tide ? (state.tidePearl ?? body.beacon) : body.beacon
            let target = pilot * 0.74 + focus * 0.26
            let lens = Camera(eye: eye, target: target, up: state.up, verticalFOV: 1.09)
            return move(follow, lens, around: pilot, amount: width * lift * nearby)
        }
        if let pass = encounter?.value(at: t), pass > 0 {
            let well = state.planet(.eclipse)
            let radial = (pilot - well.center).normalized(or: state.up)
            let side = cross([0, 1, 0], radial).normalized(or: state.right)
            // Follow the bending orbit, keeping the pilot to the left of
            // the luminous rim as the shadow grows in the other half.
            let approach = Curve.smooth(state.eclipseDistance, from: 19, to: 6)
            // Rise above the planetary plane so Meadow cannot mask the disk.
            let passBy = Curve.smooth(t, from: 33.92, to: 35.15)
            let departure = Curve.smooth(t, from: 35.19, to: 36.10)
            let altitude = Vector3(0, 12.6 - 2.14 * passBy - 3.48 * departure, 0)
            let eye = well.center + (pilot - well.center) * 0.32 + altitude + side * (2.25 - 6.1 * passBy + 8.46 * departure)
            let subject = (pilot - eye).normalized()
            let shadow = (well.center - eye).normalized()
            let viewUp = cross(shadow, subject).normalized(or: state.up)
            let tilt = Quaternion(axis: subject, radians: (approach - 0.5) * 0.24)
            let lens = Camera(eye: eye, target: eye + 0.45 * subject + 0.55 * shadow,
                              up: tilt.rotate(viewUp), verticalFOV: 1.07)
            let nearby = Curve.smooth(state.eclipseDistance, from: 21, to: 15)
            return move(follow, lens, around: pilot, amount: width * pass * nearby)
        }
        return follow
    }

    private static func sunrise(_ state: Flight, _ follow: Camera, pilot: Vector3, width: Float) -> Camera {
        let home = state.planet(.meadow)
        let telescope = IslandSite.observatory(radius: home.radius).telescope
        let bloom = home.center + home.rotation.rotate(telescope.point(0, 1.57, 0)) + [0, 2.74, 0]
        let t = Float(state.dawnTicks) * Flight.dt
        let drift = Curve.smooth(t, from: 1.1, to: 5)
        let weight = Curve.smooth(t, from: 0.85, to: 2.16) * Curve.smooth(t, from: 6.3, to: 5.18)
        let orbit = Quaternion(axis: [0, 1, 0], radians: 0.42 * drift - 0.15)
        let eye = pilot + orbit.rotate(follow.eye - pilot) * (1.08 - 0.22 * drift)
        let direction = (pilot - eye).normalized() + (bloom - eye).normalized() * 1.09
        let lens = Camera(eye: eye, target: eye + direction, up: [0, 1, 0], verticalFOV: 1.04)
        return move(follow, lens, around: pilot, amount: width * weight)
    }

    /// Interpolate the boom length and direction separately so even an
    /// oblique transition stays outside the subject. Carry the composition
    /// offset from each endpoint rather than aiming dead center mid-move.
    private static func move(_ a: Camera, _ b: Camera, around point: Vector3, amount t: Float) -> Camera {
        if t <= 0 { return a }
        if t >= 1 { return b }
        let u = a.eye - point, v = b.eye - point
        let p = u.normalized(), q = v.normalized()
        let arm = (p * (1 - t) + q * t).normalized(or: p)
        let eye = point + arm * (u.length * (1 - t) + v.length * t)
        let aim = (a.forward + p) * (1 - t) + (b.forward + q) * t - arm
        let up = (a.up * (1 - t) + b.up * t).normalized(or: a.up)
        return Camera(eye: eye, target: eye + aim, up: up, verticalFOV: a.verticalFOV * (1 - t) + b.verticalFOV * t)
    }
}
