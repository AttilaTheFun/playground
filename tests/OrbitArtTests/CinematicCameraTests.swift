import Foundation
import ShakerGeometry
import ShakerScene
import ShakerWorld
import Testing

@Test func aStationaryTouchKeepsTheSelectedTheaterShot() {
    let flight = Flight()
    for directed in [false, true] {
        var rig = TheaterRig(directed: directed)
        let selected = rig
        // A zero-distance drag begins on pointer down, even for a tap.
        rig.rotate(0, 0)
        #expect(rig == selected)
        rig.fly(.zero, around: flight)
        #expect(rig == selected)
        rig.rotate(15, -8)
        #expect(rig.detached)
        #expect(rig.camera(flight, aspect: 1.5) != selected.camera(flight, aspect: 1.5))
    }
}

@Test func theaterPlaybackKeepsUpWithTheLiveClockAtTenHertz() {
    for fps in [10, 11, 60, 144] {
        var clock = TheaterClock()
        let live = World(clock: .init(.live)) { SolarSystem() }
        // At a large uptime successive 100 ms intervals straddle the stall limit.
        let start = 12_345_678.0
        var previous = start
        live.advance(at: start, input: { FlightInput() })
        for frame in 1...fps {
            let now = start + Double(frame) / Double(fps)
            let expected = live.advance(at: now, input: { FlightInput() })
            let steps = clock.steps(from: previous, to: now, remaining: 1_000)
            #expect(steps == expected)
            previous = now
        }
        #expect(live.tick == 120)
        let stall = clock.steps(from: previous, to: previous + 30, remaining: 1_000)
        #expect(stall == 12)
    }
}

@Test func webMovieShowsTheSelectedFrameBeforeAdvancingAndStopsAtTheClipBoundary() {
    let short = TheaterClock.clip(playhead: 1, duration: 1)
    #expect(short == 0...1)
    var clock = TheaterClock()
    let opening = clock.steps(from: 0, to: 0.1, remaining: 1, recording: true)
    let final = clock.steps(from: 0.1, to: 0.2, remaining: 1, recording: true)
    #expect(opening == 0 && final == 1)

    let clip = TheaterClock.clip(playhead: 237, duration: 12_000)
    #expect(clip == 237...7_437)
    clock = TheaterClock()
    var tick = clip.lowerBound
    // Seven ticks per frame would overshoot the final frame by three ticks.
    for frame in 0...1_029 {
        let previous = Double(frame) * 7 / 120
        let now = Double(frame + 1) * 7 / 120
        tick += clock.steps(from: previous, to: now, remaining: clip.upperBound - tick, recording: true)
        if frame == 0 { #expect(tick == clip.lowerBound) }
        if frame == 1_028 { #expect(tick == clip.upperBound - 4) }
    }
    #expect(tick == clip.upperBound)
}

@Test func anImmediateMovieStopKeepsTheSelectedOpeningAndBoundsTheFirstPacket() {
    let start = 731
    for length in [1, 2, 3, 4, 5, 120] {
        var movie = MovieCapture(start...(start + length))
        movie.finish(at: start)
        var clock = TheaterClock()
        let opening = clock.steps(from: 0, to: 0.1, remaining: movie.end - start, recording: true)
        let packet = clock.steps(from: 0.1, to: 0.2, remaining: movie.end - start, recording: true)
        #expect(opening == 0)
        #expect(packet == min(4, length))
        #expect(start + packet == movie.end)
    }
    var movie = MovieCapture(start...(start + 120))
    movie.finish(at: start + 17)
    #expect(movie.end == start + 17)
}

@Test func aRejectedMovieFadeTimesOutIndependentlyForEachCapture() {
    var movie = MovieCapture(97...113)
    let first = movie.fadeTimedOut(at: 10)
    let waiting = movie.fadeTimedOut(at: 10.99)
    let expired = movie.fadeTimedOut(at: 11)
    #expect(!first && !waiting && expired)
    movie = MovieCapture(97...113)
    let retry = movie.fadeTimedOut(at: 12)
    #expect(!retry)
}

@Test func exportingAtTheEndKeepsTheLastMinuteOfTheFlight() {
    let minute = 60 * Flight.tickRate
    for (end, start) in [(minute - 1, 0), (minute, 0), (minute + 1, 1), (3 * minute + 17, 2 * minute + 17)] {
        let clip = TheaterClock.clip(playhead: end, duration: end)
        #expect(clip == start...end)
    }
}

@Test func aMovieStartChosenBeforeTheEndIsNeverShifted() {
    let minute = 60 * Flight.tickRate
    let end = 2 * minute + 37
    #expect(TheaterClock.clip(playhead: 0, duration: end) == 0...minute)
    #expect(TheaterClock.clip(playhead: 37, duration: end) == 37...(37 + minute))
    #expect(TheaterClock.clip(playhead: end - 1, duration: end) == (end - 1)...end)
}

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
