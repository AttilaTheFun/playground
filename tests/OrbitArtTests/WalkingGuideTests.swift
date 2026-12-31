import Foundation
import ShakerGeometry
import Testing

private func walkToNextPrompt(_ start: Flight) -> Flight {
    var f = start
    // Give a player 150 ms between stick adjustments. When the arrow
    // settles into the visible destination, keep walking straight ahead.
    for _ in 0..<40 {
        let camera = FollowCamera.shot(f, aspect: 390 / 772, intro: 0, pitch: 0, time: f.localTime)
        let bearing = WalkingGuide(f, camera: camera, aspect: 390 / 772)?.stick ?? [0, 1]
        for _ in 0..<18 {
            f.step(.init(move: bearing))
            if f.objective != start.objective { return f }
        }
    }
    return f
}

@Test func emberGuideLeadsOutOfTheArchEvenAfterAWrongTurn() throws {
    var f = Flight()
    for sample in FlightTour.inputs {
        f.step(sample)
        if f.ground == .ember && f.objective == .beacon { break }
    }
    try #require(f.emberBell && f.ground == .ember)
    for delay in [0, 84, 240] {
        var state = f
        for _ in 0..<delay { state.step(.init()) }
        let camera = FollowCamera.shot(state, aspect: 390 / 772, intro: 0, pitch: 0, time: state.localTime)
        let arrow = try #require(WalkingGuide(state, camera: camera, aspect: 390 / 772))
        if delay == 0 { #expect(arrow.stick.y < -0.9) }
        if delay == 84 { #expect(arrow.stick.x < -0.9) }
        if delay == 240 { #expect(arrow.stick.y > 0.9) }
        #expect(walkToNextPrompt(state).checkpoint == .ember)
    }
    var lost = f
    for _ in 0..<60 { lost.step(.init()) }
    for _ in 0..<1080 { lost.step(.init(move: [0, 1])) }
    #expect(lost.objective == .beacon)
    #expect(walkToNextPrompt(lost).checkpoint == .ember)
}

@Test func reverseBearingsStayAboveTheSuitAndClearOfThePrompt() throws {
    var f = Flight()
    var checked: Set<PlanetID> = []
    for input in FlightTour.inputs {
        f.step(input)
        guard let id = f.ground, f.objective == .beacon || f.objective == .home,
              checked.insert(id).inserted else { continue }
        var back = f
        back.up = back.normal
        let offset = back.position - back.objectiveTarget
        back.forward = (offset - back.normal * dot(offset, back.normal)).normalized()
        for aspect: Float in [390 / 844, 350 / 580, 844 / 390] {
            let camera = FollowCamera.shot(back, aspect: aspect, intro: 0, pitch: 0, time: back.localTime)
            let guide = try #require(WalkingGuide(back, camera: camera, aspect: aspect))
            #expect(guide.stick.y < -0.9)
            #expect(dot(guide.nose, camera.vertical) < 0)
            var arrow = OrbitMesh()
            arrow.paperArrow(guide, time: back.localTime)
            #expect(arrow.count == 8 * 3)
            for i in stride(from: 0, to: arrow.data.count, by: 3) {
                let point = arrow.data[i]
                let ray = Vector3(point.x, point.y, point.z) - camera.eye
                let scale = 0.5 / (dot(ray, camera.forward) * tan(camera.verticalFOV * 0.5))
                let x = 0.5 + scale * dot(ray, camera.right) / aspect
                let y = 0.5 - scale * dot(ray, camera.vertical)
                #expect((0.02...0.98).contains(x))
                #expect(y > (aspect < 1 ? 0.25 : 0.17) && y < 0.64)
            }
        }
        let reached = walkToNextPrompt(back)
        #expect(reached.objective != back.objective)
        if id == .meadow {
            #expect(reached.won)
            var star = OrbitMesh()
            star.homeStar(back, time: back.localTime)
            for world in PlanetID.allCases {
                #expect(star.data.contains(SIMD4(world.voiceColor, 1)))
            }
        }
    }
    #expect(checked == [.frost, .tide, .ember, .chime, .meadow])
}

@Test func noWalkingArrowOnTitleLaunchOrExpertRoute() {
    var f = Flight()
    #expect(WalkingGuide.bearing(f) == nil)
    for sample in FlightTour.countermelody {
        f.step(sample)
        if WalkingGuide.bearing(f) != nil {
            Issue.record("Unexpected walking guide at expert tick \(f.tick)")
            return
        }
    }
    #expect(f.won)
}
