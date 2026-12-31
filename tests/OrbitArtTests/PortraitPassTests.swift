import Foundation
import ShakerGeometry
import ShakerScene
import Testing

/// Eclipse is drawn on the sky. Test the *rim* against the viewport
/// and every foreground planet, not just the center of the disk.
private func clearRim(_ f: Flight, _ camera: Camera, aspect: Float) -> Bool {
    let eclipse = f.planet(.eclipse)
    let ray = eclipse.center - camera.eye
    let axis = ray.normalized()
    let radius = 2 * atan2(eclipse.radius, 2 * ray.length)
    let v = camera.verticalFOV * 0.5
    let h = atan(aspect * tan(v))
    let depth = dot(axis, camera.forward)
    guard sin(h) * depth - cos(h) * abs(dot(axis, camera.right)) > sin(radius),
          sin(v) * depth - cos(v) * abs(dot(axis, camera.vertical)) > sin(radius) else { return false }
    for body in f.planets where body.id != .eclipse {
        let d = body.center - camera.eye
        let margin: Float = body.id == .meadow ? 1 : 0
        let arc = asin(min(1, (body.radius + margin) / d.length))
        if dot(axis, d.normalized()) > cos(radius + arc) { return false }
    }
    return true
}

@Test func portraitSlingshotRevealsEclipseThenHandsBackTheLanding() {
    var ready = Flight()
    for sample in FlightTour.inputs {
        ready.step(sample)
        if ready.objective == .sling { break }
    }
    for aspect: Float in [390 / 772, 360 / 850] {
        for delay in [0, 110, 216] {
            var f = ready
            var pass = PortraitPass()
            for _ in 0..<delay { f.step(.init()) }
            var previous: Camera?
            var longest = 0, visible = 0, shoulder = 0
            var turn: Float = 0
            var margin: Float = 1
            for age in 0..<610 {
                f.step(.init(jump: age == 0))
                pass.advance(f, turn: 0, pitch: 0)
                let follow = FollowCamera.shot(f, aspect: aspect, intro: 0, pitch: 0, time: f.localTime)
                let camera = pass.shot(f, following: follow, aspect: aspect)
                if f.ground != nil {
                    #expect(camera == follow && f.ground == .meadow)
                    break
                }
                guard camera.isValid else {
                    Issue.record("Invalid portrait view at tick \(f.tick)")
                    return
                }
                if let prior = previous {
                    turn = max(turn, (camera.forward - prior.forward).length, (camera.right - prior.right).length)
                }
                previous = camera
                let pilot = f.position + f.up * 0.78 - camera.eye
                let half = dot(pilot, camera.forward) * tan(camera.verticalFOV / 2)
                let x = dot(pilot, camera.right) / (aspect * half)
                let y = dot(pilot, camera.vertical) / half
                margin = min(margin, (1 - abs(x)) / 2, (1 - abs(y)) / 2)
                visible = camera != follow && clearRim(f, camera, aspect: aspect) ? visible + 1 : 0
                longest = max(longest, visible)
                shoulder = camera == follow ? shoulder + 1 : 0
            }
            #expect(f.ground == .meadow && shoulder > 60)
            #expect(longest > 100 && margin > 0.18 && turn < 0.020)
        }
    }
}

@Test func aLookCanInterruptTheSweepWithoutASecondAutomaticPan() {
    let aspect: Float = 390 / 772
    var f = Flight()
    var panned = PortraitPass(), tilted = PortraitPass()
    let untouched = PortraitPass()
    var checkedTilt = false
    var previous: Camera?
    var peak: Float = 0
    for input in FlightTour.inputs {
        let turn: Float = f.objective == .flyby && (1.7...2.5).contains(f.airTime) ? 1 : 0
        var command = input
        command.turn = turn
        f.step(command)
        panned.advance(f, turn: turn, pitch: 0)
        tilted.advance(f, turn: 0, pitch: 0.1)
        guard f.objective == .flyby else { continue }
        let follow = FollowCamera.shot(f, aspect: aspect, intro: 0, pitch: 0, time: f.localTime)
        let camera = panned.shot(f, following: follow, aspect: aspect)
        if let prior = previous, f.airTime < 3.16 {
            peak = max(peak, (camera.forward - prior.forward).length, (camera.right - prior.right).length)
        }
        if !checkedTilt && f.airTime > 1.5 {
            var look = panned
            look.advance(f, turn: 0, pitch: 0.1)
            let down = FollowCamera.shot(f, aspect: aspect, intro: 0, pitch: 0.1, time: f.localTime)
            let tilted = look.shot(f, following: down, aspect: aspect, pitch: 0.1)
            #expect(tilted.eye == camera.eye && camera != follow)
            #expect(dot(camera.vertical, tilted.forward) < -0.09)
            checkedTilt = true
        }
        if f.airTime > 2.6 { #expect(camera == follow) }
        #expect(tilted.shot(f, following: follow, aspect: aspect) == follow)
        #expect(untouched.shot(f, following: follow, aspect: 1) == follow)
        previous = camera
    }
    #expect(checkedTilt && peak < 0.033)
}

@Test func theExpertRingsKeepTheirOwnView() {
    var f = Flight()
    let pass = PortraitPass()
    var samples = 0
    for sample in FlightTour.countermelody {
        f.step(sample)
        guard f.checkpoint == .chime, f.guided else { continue }
        samples += 1
        let follow = FollowCamera.shot(f, aspect: 0.45, intro: 0, pitch: 0, time: f.localTime)
        #expect(pass.shot(f, following: follow, aspect: 0.45) == follow)
    }
    #expect(samples > 100)
}

@Test func lookingBackAtChimeOnTakeoffKeepsTheShoulderView() {
    var f = Flight()
    var pass = PortraitPass()
    var samples = 0
    for input in FlightTour.inputs {
        if f.objective == .sling && input.jump { f.forward = -f.forward }
        f.step(input)
        pass.advance(f, turn: input.turn, pitch: 0)
        guard f.objective == .flyby else { continue }
        let follow = FollowCamera.shot(f, aspect: 0.45, intro: 0, pitch: 0, time: f.localTime)
        #expect(pass.shot(f, following: follow, aspect: 0.45) == follow)
        samples += 1
    }
    #expect(samples > 200)
}
