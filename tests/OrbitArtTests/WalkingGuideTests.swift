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

@MainActor @Test func thePaperGuideFollowsTheSparksOutAndBackOnFrostAndTide() throws {
    var flight = Flight()
    let controls = OrbitControls()
    func walk(_ ticks: Int, _ move: SIMD2<Float> = .zero) {
        controls.setMove(move)
        for _ in 0..<ticks { flight.step(controls.sample(for: flight)) }
    }

    walk(100)
    for id in [PlanetID.frost, .tide] {
        controls.setJump(true)
        walk(8)
        controls.setJump(false)
        walk(330)
        try #require(flight.ground == id)
        for _ in 0..<40 where flight.objective == .beacon { walk(18, [0, 1]) }
        walk(120)
        if id == .tide {
            try #require(flight.objective == .pearl)
            controls.setAction(true)
            walk(110)
            controls.setAction(false)
            walk(100)
        }
        try #require(flight.canLaunch && flight.canListen)
        #expect(WalkingGuide.bearing(flight) == nil)
        flight.step(.init(listen: true))

        // Use only the visible arrow. Aiming from the underlying target
        // would let this pass even when the next spark is offscreen.
        var paper = OrbitMesh()
        for _ in 0..<100 where flight.objective == .overtone {
            let aspect: Float = 390 / 772
            let camera = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.localTime)
            let guide = WalkingGuide(flight, camera: camera, aspect: aspect)
            if let guide { paper.paperArrow(guide, time: flight.localTime) }
            walk(18, guide?.stick ?? [0, 1])
        }
        #expect(paper.data.contains(SIMD4(tint(0xff78b5), 1)))
        #expect(paper.data.contains(SIMD4(tint(0x83ffeb), 1)))
        #expect(flight.secrets.contains(id))
        #expect(flight.trail == nil && flight.canLaunch)
        walk(230)
    }
}

@Test func exploreAfterDawnRevealsMeadowsLastTrailOnlyOnRequest() throws {
    var flight = Flight()
    flight.step(.init(overtones: Flight.mask(for: [.frost, .tide, .ember, .chime])))
    for sample in FlightTour.inputs.dropFirst() {
        flight.step(sample)
        if flight.dawn == 1 { break }
    }
    try #require(flight.dawn == 1 && flight.clueWorld == .meadow)
    func sparks() -> OrbitMesh {
        var mesh = OrbitMesh()
        mesh.overtoneSparks(flight, time: flight.localTime)
        return mesh
    }
    #expect(sparks().data.isEmpty && WalkingGuide.bearing(flight) == nil)
    flight.step(.init(listen: true))
    #expect(sparks().data.contains(SIMD4(tint(0xff78b5), 1)))
    flight.step(.init(listen: false))
    #expect(sparks().data.isEmpty && WalkingGuide.bearing(flight) == nil)
    flight.step(.init(listen: true))

    // Follow only the visible paper folds, including the turn at the note.
    let aspect: Float = 390 / 844
    var paper = OrbitMesh()
    for _ in 0..<160 where flight.objective == .overtone {
        let camera = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.localTime)
        let guide = WalkingGuide(flight, camera: camera, aspect: aspect)
        if let guide { paper.paperArrow(guide, time: flight.localTime) }
        let move = guide?.stick ?? [0, 1]
        for _ in 0..<12 { flight.step(.init(move: move)) }
    }
    #expect(paper.data.contains(SIMD4(tint(0xff78b5), 1)))
    #expect(paper.data.contains(SIMD4(tint(0x83ffeb), 1)))
    #expect(flight.allSecrets && flight.objective == .dawn && flight.trail == nil)
    #expect(sparks().data.isEmpty && WalkingGuide.bearing(flight) == nil)
}

@Test func aChanceEncounterLeavesRoseTracksTowardTheNoteInsteadOfThePad() throws {
    var f = Flight()
    for _ in 0..<310 { f.step(.init(move: [0.94, 0.34])) }
    try #require(f.objective == .returnToPad && f.secretProximity > 0.45)
    #expect(WalkingGuide.bearing(f) == nil)
    let star = try #require(f.secretLocation(.meadow))
    var mesh = OrbitMesh()
    mesh.signals(f, time: f.localTime)
    let rose = SIMD4(tint(0xff78b5), Float(0.98))
    let i = try #require(mesh.data.dropFirst(2).firstIndex(of: rose))
    let tip = mesh.data[i - 2]
    let direction = Vector3(tip.x, tip.y, tip.z) - f.position
    #expect(dot(direction, star - f.position) > 0)
    #expect(dot(direction, f.objectiveTarget - f.position) < 0)
}
