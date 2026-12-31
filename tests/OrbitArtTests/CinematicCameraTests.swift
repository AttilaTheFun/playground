import Foundation
import ShakerGeometry
import ShakerScene
import ShakerWorld
import Testing

@Test func aMovieSeekRecoversDawnWithoutChangingThePortraitFollowShot() {
    var flight = Flight()
    for input in FlightTour.inputs { flight.step(input) }
    let portrait = CinematicCamera.shot(state: flight, aspect: 0.46)
    #expect(portrait == FollowCamera.shot(flight, aspect: 0.46, intro: 0, pitch: 0, time: flight.localTime))
    let final = CinematicCamera.shot(state: flight, aspect: 16 / 9)
    _ = CinematicCamera.shot(state: Flight(), aspect: 16 / 9)
    #expect(final == CinematicCamera.shot(state: flight, aspect: 16 / 9))
    let meadow = flight.planet(.meadow)
    let scope = IslandSite.observatory(radius: meadow.radius).telescope
    let sun = meadow.center + meadow.rotation.rotate(scope.point(0, 1.57, 0)) + [0, 2.74, 0]
    let subject = flight.position + flight.up * 0.78
    #expect(dot(sun - final.eye, final.vertical) > 0)
    #expect(dot(subject - final.eye, final.vertical) < 0)
}

@Test func theDirectorFollowsArrivalsAndTheFlybyEvenAfterALongWaitOnMeadow() {
    let aspect: Float = 16 / 9
    for delay in [0, 3900] {
        let world = Expedition(clock: .init(.manual)) { SolarSystem() }
        for _ in 0..<delay { world.advance(.init()) }
        var pilot = FlightTour()
        var frames: [PlanetID: (tick: Int, camera: Camera)] = [:]
        for i in 0..<5600 {
            if world.state.won { break }
            if delay == 0 {
                guard i < FlightTour.inputs.count else { break }
                world.advance(FlightTour.inputs[i])
            } else {
                world.advance(pilot.input(for: world.state))
            }
            let f = world.state
            let id: PlanetID
            if f.objective == .flyby && f.eclipseDistance < 7.5 {
                id = .eclipse
            } else if let ground = f.ground, ground == .tide || ground == .chime,
                      (1.8...2.1).contains(f.landingAge) {
                id = ground
            } else { continue }
            guard frames[id] == nil else { continue }
            let shot = CinematicCamera.shot(state: f, aspect: aspect)
            let subject = f.position + f.up * 0.78
            if id == .eclipse {
                #expect(dot(subject - shot.eye, shot.right) < 0)
                #expect(dot(f.planet(.eclipse).center - shot.eye, shot.right) > 0)
            } else {
                #expect(dot(shot.eye - subject, f.up) > 4)
            }
            let follow = FollowCamera.shot(f, aspect: 0.46, intro: 0, pitch: 0, time: f.localTime)
            #expect(CinematicCamera.shot(state: f, aspect: 0.46) == follow)
            frames[id] = (world.tick, shot)
        }
        #expect(Set(frames.keys) == [.tide, .chime, .eclipse])
        for frame in frames.values.sorted(by: { $0.tick > $1.tick }) {
            world.seek(to: frame.tick)
            #expect(CinematicCamera.shot(state: world.state, aspect: aspect) == frame.camera)
        }
    }
}

@Test func theDirectorKeepsTheTwoSubjectsInViewThroughoutTheFlyby() {
    var flight = Flight()
    let aspect: Float = 16 / 9
    var previous = CinematicCamera.shot(state: flight, aspect: aspect)
    var samples = 0
    var turn: Float = 0
    var clearance: Float = .infinity
    for input in FlightTour.inputs {
        flight.step(input)
        let lens = CinematicCamera.shot(state: flight, aspect: aspect)
        let well = flight.planet(.eclipse)
        let distance = (well.center - lens.eye).length
        clearance = min(clearance, distance - well.radius)
        turn = max(turn, (lens.right - previous.right).length, (lens.forward - previous.forward).length)
        previous = lens
        guard lens.isValid else {
            Issue.record("Invalid movie view at tick \(flight.tick)")
            return
        }
        guard flight.eclipseDistance < 7 else { continue }
        let span = tan(lens.verticalFOV / 2)
        func screen(_ point: Vector3) -> Point2 {
            let v = point - lens.eye
            let depth = dot(v, lens.forward) * span
            return [dot(v, lens.right) / (aspect * depth), dot(v, lens.vertical) / depth]
        }
        let pilot = screen(flight.position + flight.up * 0.78)
        let eclipse = screen(well.center)
        #expect((-0.8 ... -0.08).contains(pilot.x) && abs(pilot.y) < 0.55)
        #expect((0.08 ... 0.64).contains(eclipse.x) && abs(eclipse.y) < 0.32)
        // The event horizon is on the sky layer. Check the entire disk
        // against each intervening planet, even a distant one.
        let axis = (well.center - lens.eye).normalized()
        let size = 2 * atan2(well.radius, 2 * distance)
        for body in flight.planets where body.id != .eclipse {
            let v = body.center - lens.eye
            let separation = acos(min(1, max(-1, dot(axis, v.normalized()))))
            #expect(separation > size + asin(body.radius / v.length))
        }
        samples += 1
    }
    #expect(samples > 50)
    #expect(clearance > 0.40 && turn < 0.055)
}
