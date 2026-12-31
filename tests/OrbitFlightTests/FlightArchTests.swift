import Foundation
import ShakerGeometry
import Testing

private func inArch(x: Float = 0, angle: Float = 1.35) -> Flight {
    var flight = Flight()
    flight.ground = .ember
    flight.checkpoint = .tide
    flight.goal = .ember
    let body = flight.planet(.ember)
    let radius = (body.radius * body.radius - x * x).squareRoot()
    let local = EmberStrip.outward(angle) * radius + Vector3(x, 0, 0)
    flight.normal = local.normalized()
    flight.up = flight.normal
    flight.forward = EmberStrip.along(angle)
    flight.position = body.center + local
    return flight
}

private func contact(_ flight: Flight) -> EmberStrip {
    let body = flight.planet(.ember)
    return EmberStrip(point: body.rotation.inverse.rotate(flight.position - body.center))
}

@Test func highJumpsAndRepulsionRespectTheCeiling() {
    for repel in [false, true] {
        var flight = inArch()
        if repel {
            flight.step(.init(action: true, tool: .repel))
        } else {
            flight.step(.init(jump: true, tune: .init(property: .jumpSpeed, value: 14)))
        }
        #expect(flight.ground == nil && !flight.inverted)
        var highest: Float = 0
        for tick in 0..<460 where flight.ground == nil {
            flight.step(.init(action: repel && tick < 90))
            highest = max(highest, contact(flight).radius)
        }
        #expect((8.5...8.6).contains(highest))
        #expect(flight.ground == .ember && !flight.emberBell && flight.failures == 0)
    }
}

@Test func droppingOntoTheRoofSlidesToAnExitAndLandsOutside() {
    var flight = inArch()
    flight.ground = nil
    flight.position += flight.normal * 6.8
    flight.velocity = -flight.normal * 7
    var step: Float = 0
    var landedOnRoof = false
    for _ in 0..<850 where flight.ground == nil {
        let point = flight.position
        flight.step(.init())
        step = max(step, (flight.position - point).length)
        let sample = contact(flight)
        if (0.82...1.92).contains(sample.angle) {
            if sample.radius < 11.4 { landedOnRoof = true }
            #expect(sample.radius > 11.3)
        }
    }
    #expect(landedOnRoof && step < 0.1)
    #expect(flight.ground == .ember && flight.failures == 0 && !flight.emberBell)
}

@Test func aMissedEntranceCanBeFoundFromEitherSideOfTheArch() {
    for side: Float in [-1, 1] {
        var inside = inArch()
        for _ in 0..<135 { inside.step(.init(move: [side, 0])) }
        #expect(abs(contact(inside).x) < 1.67)

        var flight = inArch(x: side * 4.7)
        var crossedWall = false
        for _ in 0..<460 where flight.objective != .latch {
            let delta = flight.objectiveTarget - flight.position
            let x = dot(delta, flight.right), y = dot(delta, flight.forward)
            let length = max(0.01, (x * x + y * y).squareRoot())
            flight.step(.init(move: [x / length, y / length]))
            let sample = contact(flight)
            if (0.82...1.92).contains(sample.angle) && (1.7...4.25).contains(abs(sample.x)) {
                crossedWall = true
            }
        }
        #expect(!crossedWall && flight.objective == .latch)
        flight.step(.init(action: true))
        #expect(flight.inverted)
    }
}

@Test func listeningOutsideEmberGuidesThePilotThroughEitherMouth() throws {
    for side: Float in [-1, 1] {
        for angle: Float in [1.30, 1.80] {
            var flight = inArch(x: side * 4.7, angle: angle)
            flight.emberBell = true
            flight.lit = [.meadow, .frost, .tide, .ember]
            flight.checkpoint = .ember
            flight.goal = .chime
            flight.step(.init(listen: true))
            let first = try #require(flight.trail?.index)
            #expect(first == (angle < 1.4 ? 2 : 3))
            // Follow the visible paper arrow, updating the stick ten times a second.
            for _ in 0..<70 where flight.trail?.index == first {
                let aspect: Float = 390 / 844
                let camera = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.localTime)
                let move = WalkingGuide(flight, camera: camera, aspect: aspect)?.stick ?? [0, 1]
                for _ in 0..<12 { flight.step(.init(move: move)) }
            }
            #expect(abs(contact(flight).x) < FlightArch.inside && flight.trail?.index == first + 1)
        }
    }
}

@Test func aLateArrivalUsesAnOpenLaunchArcWhenTheArchFacesChime() {
    var flight = Flight()
    for _ in 0..<4933 { flight.step(.init()) }
    var tour = FlightTour()
    for _ in 0..<6000 where !flight.won { flight.step(tour.input(for: flight)) }
    #expect(flight.won && flight.failures == 0)
}

@Test func increasingGravityMidFlipCannotPullThePilotThroughTheFloor() {
    for x: Float in [-1.6, 0, 1.6] {
        for delay in [0, 12] {
            var flight = inArch(x: x, angle: 1)
            var clearance: Float = 10
            let strong = FlightTuning(property: .gravity, value: 40, planet: .ember)
            for tick in 0..<180 where !flight.onStrip {
                flight.step(.init(action: tick == 0, tune: tick == delay ? strong : nil))
                let body = flight.planet(.ember)
                clearance = min(clearance, (flight.position - body.center).length - body.radius)
            }
            #expect(clearance > -0.0001 && flight.onStrip)
            #expect(flight.value(for: .gravity, planet: .ember) == 40)
        }
    }
}

@Test func fastRotationResolvesRoofAndWallContactsWithoutChangingSides() throws {
    let radial = EmberStrip.outward(1.43)
    let body = Flight().planet(.ember)
    // Two successive pilot samples expressed in the new rotating frame.
    let above = try #require(FlightArch.contact(
        from: radial * 9.067 + Vector3(3.588, 0, 0),
        to: radial * 9.03 + Vector3(3.50, 0, 0),
        up: radial, radius: body.radius, airborne: true))
    #expect(above.slide != .zero && abs(above.point.x - 3.50) < 0.001)
    let corner = try #require(FlightArch.contact(
        from: radial * 8.51 + Vector3(1.59, 0, 0),
        to: radial * 8.62 + Vector3(1.75, 0, 0),
        up: radial, radius: body.radius, airborne: true))
    let point = EmberStrip(point: corner.point)
    #expect(point.x <= 1.65 && point.radius <= 8.55)
}
