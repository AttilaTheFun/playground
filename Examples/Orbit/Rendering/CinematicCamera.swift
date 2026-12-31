import Foundation
import ShakerGeometry
import ShakerScene
import ShakerWorld

/// Use the pilot's landing and flight clocks. A seek, export or second
/// attempt can reconstruct the shot without playing earlier frames.
enum CinematicCamera {
    private static let crane = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 0.4), Timed(1, at: 1.95), Timed(0, at: 3.82),
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    private static let encounter = TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 0.28), Timed(1, at: 1.50), Timed(1, at: 2.85), Timed(0, at: 4.08),
    ]) { a, b, t in a + (b - a) * Curve.smooth(t) }

    static func shot(state: Flight, aspect: Float) -> Camera {
        let follow = FollowCamera.shot(state, aspect: aspect, intro: 0, pitch: 0, time: state.localTime)
        let width = Curve.smooth(aspect, from: 1.08, to: 1.56)
        let pilot = state.position + state.up * 0.78
        let t = state.time
        if !state.won && t < 3.15 {
            // Start at visor height, sweep over the wildflowers and let the
            // pilot lead the camera away from the hill on the first jump.
            let narrow = 1 - width
            let ascent = Curve.smooth(t / (2.72 - narrow))
            let angle = 2.56 - 2.49 * ascent
            let offset = state.right * sin(angle) - state.forward * cos(angle)
            // Center the visor on a phone. In a short, nearly square
            // preview pull back and leave more room below for the timeline.
            let compact = narrow * Curve.smooth(aspect, from: 0.38, to: 1.06)
            let reach = 2.24 + ascent * 2.06 + 1.90 * compact * (1 - ascent)
            let eye = pilot + offset * reach + state.up * (0.29 + 1.25 * ascent)
            let side = cross(pilot - eye, state.up).normalized()
            let target = pilot + side * (0.37 - 0.31 * narrow) - state.up * (0.30 * narrow + 0.65 * compact)
            let lens = Camera(eye: eye, target: target, up: state.up, verticalFOV: 0.86 + 0.12 * ascent + 0.32 * narrow)
            let weight = Curve.smooth(t, from: 3.15 - 1.35 * narrow, to: 1.65 - 0.55 * narrow)
            return move(follow, lens, around: pilot, amount: weight)
        }
        guard width > 0 else { return follow }
        if state.won {
            return sunrise(state, follow, pilot: pilot, width: width)
        }
        // Keep the trial rings in the pilot's line of sight.
        guard state.countermelody == nil else { return follow }
        // Lighting the beacon moves it from goal to checkpoint. Carry the
        // sweep through that change, easing out early on a quick departure.
        let tide = state.goal == .tide || state.checkpoint == .tide
        let chime = state.goal == .chime || state.checkpoint == .chime
        let age = state.airTime
        var shot = follow
        if (tide || chime), age < 0.65,
           let lift = crane?.value(at: state.landingAge), lift > 0 {
            let body = state.planet(tide ? .tide : .chime)
            let nearby = Curve.smooth((pilot - body.beacon).length, from: 9, to: 4)
            let sweep = (state.landingAge - 1.95) * 0.48
            let behind = Quaternion(axis: state.up, radians: sweep).rotate(-state.forward)
            let eye = pilot + (tide ? 5.1 : 7.15) * state.up + 2.48 * behind
            let focus = tide ? (state.tidePearl ?? body.beacon) : body.beacon
            let target = pilot * 0.74 + focus * 0.26
            let lens = Camera(eye: eye, target: target, up: state.up, verticalFOV: 1.09)
            let grounded = Curve.smooth(age, from: 0.65, to: 0)
            shot = move(follow, lens, around: pilot, amount: width * lift * nearby * grounded)
        }
        if state.checkpoint == .chime, state.guided, let pass = encounter?.value(at: age), pass > 0 {
            let well = state.planet(.eclipse)
            let radial = (pilot - well.center).normalized(or: state.up)
            let side = cross([0, 1, 0], radial).normalized(or: state.right)
            // Follow the bending orbit, keeping the pilot to the left of
            // the luminous rim as the shadow grows in the other half.
            let approach = Curve.smooth(state.eclipseDistance, from: 19, to: 6)
            // Rise above the planetary plane so Meadow cannot mask the disk.
            let passBy = Curve.smooth(age, from: 1.44, to: 2.67)
            let departure = Curve.smooth(age, from: 2.71, to: 3.62)
            let altitude = Vector3(0, 12.6 - 2.14 * passBy - 3.48 * departure, 0)
            let eye = well.center + (pilot - well.center) * 0.32 + altitude + side * (2.25 - 6.1 * passBy + 8.46 * departure)
            let subject = (pilot - eye).normalized()
            let shadow = (well.center - eye).normalized()
            let viewUp = cross(shadow, subject).normalized(or: state.up)
            let tilt = Quaternion(axis: subject, radians: (approach - 0.5) * 0.24)
            let lens = Camera(eye: eye, target: eye + 0.45 * subject + 0.55 * shadow,
                              up: tilt.rotate(viewUp), verticalFOV: 1.07)
            let nearby = Curve.smooth(state.eclipseDistance, from: 21, to: 15)
            // A boosted flight can reach the hill before the shot ends.
            let home = state.planet(.meadow)
            let clearance = (state.position - home.center).length - home.radius
            let airborne = Curve.smooth(clearance, from: 0, to: 3)
            return move(shot, lens, around: pilot, amount: width * pass * nearby * airborne)
        }
        return shot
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
