import Foundation
import ShakerGeometry
import Testing

private let radii: [Float] = [9, 5.4, 7, 6.2, 5.8]

private func vector(_ p: SIMD4<Float>) -> Vector3 { [p.x, p.y, p.z] }

@Test func thePlayheadAloneCanRewindMovingDetailsOnARotatingPlanet() {
    let spin = Quaternion(axis: [0.3, 1, -0.2], radians: 2.15)
    let center = Vector3(13, 11, -20)
    var total = 0
    for (id, radius) in radii.enumerated() {
        func frame(_ time: Float, moved: Bool = false) -> [SIMD4<Float>] {
            var mesh = OrbitMesh()
            mesh.islandAccents(id, radius: radius, center: moved ? center : .zero,
                               rotation: moved ? spin : .identity, distance: 0, time: time)
            return mesh.data
        }
        let first = frame(2.1)
        let later = frame(5.3)
        let rewind = frame(2.1)
        let transformed = frame(2.1, moved: true)
        #expect(!first.isEmpty && first != later)
        #expect(first == rewind)
        #expect(first.count == transformed.count)
        total += first.count / 9
        for i in stride(from: 0, to: first.count, by: 3) {
            let local = vector(first[i])
            let world = vector(transformed[i])
            if !world.finite || (world - center - spin.rotate(local)).length > 0.00003 {
                Issue.record("Moving island \(id) detail did not follow its parent")
                return
            }
        }
    }
    #expect(total < 450)
}

@Test func chimeKeepsTheClockFaceOpenForTheMovingBubble() {
    let radius = radii[4]
    for detail in 0...2 {
        let data = Islands.mesh(4, radius: radius, detail: detail).data
        var cap: Float = 0, summit: Float = 0
        for i in stride(from: 0, to: data.count, by: 3) {
            let p = vector(data[i])
            guard p.normalized().y > 0.50 else { continue }
            cap = max(cap, p.length - radius)
            if p.x * p.x + p.z * p.z <= 1.6 * 1.6 { summit = max(summit, p.length - radius) }
        }
        #expect(cap < 0.17)
        #expect(summit < 0.08)
    }
}

// Two-sided rays also catch accidental rock or a reversed roof through
// the middle of a triangle, where testing only its vertices would miss it.
private func nearestHit(_ origin: Vector3, _ direction: Vector3, _ mesh: OrbitMesh) -> Float {
    let data = mesh.data
    var nearest = Float.infinity
    for i in stride(from: 0, to: data.count, by: 9) {
        let a = vector(data[i]), ab = vector(data[i + 3]) - a, ac = vector(data[i + 6]) - a
        let p = cross(direction, ac)
        let det = dot(ab, p)
        guard abs(det) > 1e-8 else { continue }
        let t = origin - a, u = dot(t, p) / det
        guard u >= -1e-5, u <= 1.00001 else { continue }
        let q = cross(t, ab), v = dot(direction, q) / det
        guard v >= -1e-5, u + v <= 1.00001 else { continue }
        let hit = dot(ac, q) / det
        if hit > 0 { nearest = min(nearest, hit) }
    }
    return nearest
}

@Test func theFlockLeavesRoomForThePortraitTitle() {
    let flight = Flight()
    let frost = flight.planet(.frost)
    var highest: Float = 1
    for frame in 0..<300 {
        let t = Float(frame) / 10
        let shot = FollowCamera.shot(flight, aspect: 390 / 844, intro: 1, pitch: 0, time: t)
        var birds = OrbitMesh()
        birds.islandAccents(frost.id.rawValue, radius: frost.radius, center: frost.center,
                            rotation: frost.rotation, distance: 0, time: t)
        let scale = 0.5 / tan(shot.verticalFOV * 0.5)
        for i in stride(from: 0, to: birds.data.count, by: 3) {
            let p = vector(birds.data[i]) - shot.eye
            highest = min(highest, 0.5 - scale * dot(p, shot.vertical) / dot(p, shot.forward))
        }
    }
    #expect((0.23...0.33).contains(highest))
}

@Test func thePortraitTitleKeepsTheObservatoryAndCourierInViewThroughoutThePan() {
    let flight = Flight()
    let dome = IslandSite.observatory(radius: flight.planet(.meadow).radius).point(0, 2.1, 0)
    for aspect: Float in [390 / 844, 350 / 580, 620 / 700, 0.96] {
        for second in 0...30 {
            let shot = FollowCamera.shot(flight, aspect: aspect, intro: 1, pitch: 0, time: Float(second))
            func screen(_ point: Vector3) -> SIMD2<Float> {
                let p = point - shot.eye
                let scale = 0.5 / (tan(shot.verticalFOV * 0.5) * dot(p, shot.forward))
                return [0.5 + scale * dot(p, shot.right) / aspect, 0.5 - scale * dot(p, shot.vertical)]
            }
            let visor = screen(flight.position + flight.up * 1.13)
            let tower = screen(dome)
            #expect(tower.x > 0.1 && tower.x < visor.x - 0.16)
            #expect(visor.x > 0.45 && visor.x < 0.65)
            #expect(screen(flight.planet(.frost).center).x > visor.x + 0.17)
            #expect(screen(flight.position).y < 0.82)
        }
    }
}

@Test func panningAcrossIceRetractsAndRestoresTheCameraContinuously() {
    var flight = Flight()
    let frost = flight.planet(.frost)
    let mesh = Islands.mesh(frost.id.rawValue, radius: frost.radius, detail: 2)
    let n = Vector3(-0.76, 0.65, 0).normalized()
    flight.ground = .frost
    flight.position = frost.center + n * frost.radius
    flight.up = n
    flight.normal = n
    for aspect: Float in [0.46, 1.6] {
        var previous: Vector3?
        var movement: Float = 0, shortest: Float = .infinity, longest: Float = 0
        for degree in 0...360 {
            flight.forward = Quaternion(axis: n, radians: Float(degree) * .pi / 180).rotate([0, 0, -1])
            let lens = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: 0)
            if let previous { movement = max(movement, (previous - lens.eye).length) }
            previous = lens.eye
            let ray = flight.position + flight.up * 1.14 - lens.eye
            shortest = min(shortest, ray.length)
            longest = max(longest, ray.length)
            if degree.isMultiple(of: 45) {
                let hit = nearestHit(lens.eye - frost.center, ray.normalized(), mesh)
                #expect(hit > ray.length - 0.14)
            }
        }
        #expect(shortest > 1.5 && longest - shortest > 1)
        #expect(movement < 0.17)
    }
}

@Test func turningAwayFromEitherWallKeepsBootsAndHelmetInThePortraitFrame() {
    var flight = Flight()
    let ember = flight.planet(.ember)
    let outward = EmberStrip.outward(1.14)
    let along = EmberStrip.along(1.14)
    flight.ground = .ember
    for ceiling in [false, true] {
        for x: Float in [-1.65, 1.65] {
            let radius = ceiling ? ember.radius + EmberStrip.height : (ember.radius * ember.radius - x * x).squareRoot()
            let point = outward * radius + Vector3(x, 0, 0)
            flight.position = ember.center + point
            flight.strip = ceiling ? EmberStrip(point: point) : nil
            flight.up = ceiling ? -outward : point.normalized()
            flight.normal = flight.up
            for degrees in stride(from: 0, to: 360, by: 5) {
                let turn = Quaternion(axis: flight.up, radians: Float(degrees) * .pi / 180)
                flight.forward = turn.rotate(along)
                let lens = FollowCamera.shot(flight, aspect: 0.46, intro: 0, pitch: 0, time: 0)
                for height: Float in [0, 1.45] {
                    let ray = flight.position + flight.up * height - lens.eye
                    let halfHeight = dot(ray, lens.forward) * tan(lens.verticalFOV * 0.5)
                    #expect(abs(dot(ray, lens.right)) < 0.46 * halfHeight)
                    #expect(abs(dot(ray, lens.vertical)) < halfHeight)
                }
            }
        }
    }
}

@Test func theCameraKeepsThePilotInSightThroughTheFlipDropAndReturn() {
    var flight = Flight()
    let ember = Islands.mesh(3, radius: flight.planet(.ember).radius, detail: 2)
    let meadow = Islands.mesh(0, radius: flight.planet(.meadow).radius, detail: 2)
    var samples = 0
    var travel: Float = 0
    var previous: Vector3?
    for input in FlightTour.inputs {
        let age = flight.landingAge
        flight.step(input)
        let shot = FollowCamera.shot(flight, aspect: 1.6, intro: 0, pitch: 0, time: flight.time)
        if let previous { travel = max(travel, (shot.eye - previous).length) }
        previous = shot.eye
        // Inspect both contacts, the roll upright and the path past the orchard.
        let contact = flight.ground == .ember && flight.landingAge == 0 && (flight.emberBell || flight.onStrip)
        let floor = flight.ground == .ember && flight.emberBell && !flight.inverted
        let turn = floor && age < 0.7 && flight.landingAge >= 0.7
        let home = flight.objective == .home && age < 1.8 && flight.landingAge >= 1.8
        guard contact || turn || home else { continue }
        samples += 1
        let planet = flight.planet(home ? .meadow : .ember)
        func local(_ p: Vector3) -> Vector3 { planet.rotation.inverse.rotate(p - planet.center) }
        let helmet = FollowCamera.pilotOrigin(flight) + flight.up * 1.14
        for aspect: Float in [0.46, 1.6] {
            let camera = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.time)
            #expect(camera.isValid)
            let eye = local(camera.eye)
            for edge: Float in [-0.25, 0, 0.25] {
                let ray = local(helmet + flight.right * edge) - eye
                let hit = nearestHit(eye, ray.normalized(), home ? meadow : ember)
                #expect(hit >= ray.length - 0.14, "Blocked sight line at tick \(flight.tick)")
            }
        }
    }
    #expect(samples == 4)
    #expect(travel < 0.25)
}

@Test func theExpertDepartureClearsEmberAndTheCameraDoesNotReverseAtDawn() {
    var flight = Flight()
    var clearance: Float = .infinity
    var step: Float = 0
    var eyes = [Vector3.zero, Vector3.zero]
    for input in FlightTour.countermelody {
        flight.step(input)
        let departing = flight.checkpoint == .ember && flight.guided
        guard departing || flight.won else { continue }
        for (i, aspect) in [Float(0.46), 1.6].enumerated() {
            let shot = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.time)
            if departing {
                let planet = flight.planet(.ember)
                clearance = min(clearance, (shot.eye - planet.center).length - planet.radius)
            } else if flight.dawnTicks > 0 {
                step = max(step, (shot.eye - eyes[i]).length)
            }
            eyes[i] = shot.eye
        }
    }
    #expect(flight.won)
    #expect(clearance.isFinite && clearance > 0.1)
    #expect(step < 0.25)
}

@Test func dawnRevealsTheWholeFlockBeforeTheCurtain() {
    var flight = Flight()
    func sample() -> OrbitMesh {
        var mesh = OrbitMesh()
        mesh.homecoming(flight, time: flight.localTime)
        return mesh
    }
    #expect(sample().data.isEmpty)
    for input in FlightTour.inputs {
        flight.step(input)
        if flight.dawn >= 0.87 { break }
    }
    let display = sample()
    #expect(flight.won && flight.dawn < 0.96)
    #expect(display.data == sample().data)
    #expect((200...400).contains(display.data.count / 9))
    for aspect: Float in [0.46, 1.6] {
        let shot = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.time)
        let tangent = tan(shot.verticalFOV * 0.5)
        for i in stride(from: 0, to: display.data.count, by: 3) {
            let p = vector(display.data[i]) - shot.eye
            let extent = dot(p, shot.forward) * tangent
            if !p.finite || abs(dot(p, shot.right)) > extent * aspect || abs(dot(p, shot.vertical)) > extent {
                Issue.record("A dawn detail left the frame at aspect \(aspect)")
                return
            }
        }
    }
}

@Test func dawnCarriesTheRecordedOvertonesInTheBirdTrails() throws {
    var flight = Flight()
    for input in FlightTour.inputs {
        flight.step(input)
        if flight.dawn >= 0.87 { break }
    }
    try #require(flight.won && flight.secrets.isEmpty)
    func flock(_ take: Flight) -> OrbitMesh {
        var mesh = OrbitMesh()
        mesh.homecoming(take, time: take.localTime)
        return mesh
    }
    let plain = flock(flight)
    let rose = SIMD4(tint(0xff78b5), 0.93)
    let light = SIMD4(tint(0xffd9ed), 0.93)
    let pair = Array(repeating: rose, count: 6) + Array(repeating: light, count: 6)
    #expect(!plain.data.contains(rose) && !plain.data.contains(light))

    for id in [PlanetID.frost, .tide, .ember, .chime, .meadow] {
        flight.secrets.insert(id)
        let saved = try JSONEncoder().encode(flight)
        let replay = try JSONDecoder().decode(Flight.self, from: saved)
        let lit = flock(replay)
        #expect(lit.data == flock(flight).data)
        try #require(lit.count == plain.count)
        // Only the color slot of an existing trail vertex may change.
        var changed: [PlanetID: [SIMD4<Float>]] = [:]
        for i in plain.data.indices where plain.data[i] != lit.data[i] {
            guard i % 3 == 2,
                  let bird = PlanetID.allCases.first(where: { SIMD4($0.voiceColor, 0.93) == plain.data[i] }) else {
                Issue.record("Unexpected change to the dawn flock at index \(i)")
                return
            }
            changed[bird, default: []].append(lit.data[i])
        }
        var expected = flight.secrets
        if id == .meadow { expected.insert(.eclipse) }
        #expect(Set(changed.keys) == expected)
        #expect(changed.values.allSatisfy { $0 == pair })
    }
}

@Test func exploringAfterDawnReturnsTheLensToThePlayer() {
    var flight = Flight()
    for input in FlightTour.inputs { flight.step(input) }
    func shot() -> Vector3 {
        FollowCamera.shot(flight, aspect: 1.6, intro: 0, pitch: 0, time: flight.time).eye
    }
    let curtain = shot()
    var before = curtain
    var largest: Float = 0
    for _ in 0..<180 {
        flight.step(.init())
        let eye = shot()
        largest = max(largest, (eye - before).length)
        before = eye
    }
    #expect((curtain - before).length > 2)
    #expect(largest < 0.17)
    flight.won = false
    #expect(shot() == before)
}

@Test func emberCeilingFollowsTheGravityStripWithoutBlockingTheEntrances() {
    let radius = radii[3]
    for detail in 0...2 {
        let mesh = Islands.mesh(3, radius: radius, detail: detail)
        for theta: Float in [0.80, 0.83, 1.07, 1.32, 1.60, 1.91, 1.94] {
            let n = Vector3(0, cos(theta), sin(theta))
            for x: Float in [-1.69, 0, 1.69] {
                let start = (radius + 1.5) * n + Vector3(x, 0, 0)
                let ceiling = nearestHit(start, n, mesh) + 1.5
                if theta < 0.82 || theta > 1.92 {
                    #expect(ceiling == Float.infinity)
                } else {
                    #expect((3.74...3.81).contains(ceiling))
                }
                let floor = start - nearestHit(start, -n, mesh) * n
                #expect(abs(floor.length - radius) < 0.12)
            }
        }
    }
}

@Test func tideKeepsTheUpperFiftyDegreesOpenForLanding() {
    let radius = radii[2]
    for detail in 0...2 {
        let data = Islands.mesh(2, radius: radius, detail: detail).data
        let upper = stride(from: 0, to: data.count, by: 3).map { vector(data[$0]) }
            .filter { $0.normalized().y >= 0.64278 }
        #expect(upper.allSatisfy { $0.length - radius < 0.08 })
    }
}

@Test func geometryIsDeterministicAndFitsThePhoneBudget() throws {
    for (id, radius) in radii.enumerated() {
        var previous = 0
        for (detail, limit) in [1800, 9000, 32000].enumerated() {
            let mesh = Islands.mesh(id, radius: radius, detail: detail)
            let data = mesh.data
            let triangles = data.count / 9
            let description = "island \(id), detail \(detail)"
            try #require(data.count.isMultiple(of: 9))
            #expect(triangles > previous && triangles <= limit, "\(description) uses \(triangles) triangles")
            previous = triangles
            let again = Islands.mesh(id, radius: radius, detail: detail)
            #expect(data == again.data, "\(description) must survive a replay")
            for t in stride(from: 0, to: data.count, by: 9) {
                let a = vector(data[t])
                let crossProduct = cross(vector(data[t + 3]) - a, vector(data[t + 6]) - a)
                var sum = Vector3.zero
                for i in [t, t + 3, t + 6] {
                    let n = vector(data[i + 1])
                    let tint = data[i + 2]
                    guard vector(data[i]).finite, data[i].w == 1, data[i + 1].w == 0,
                          abs(n.lengthSquared - 1) < 0.0001,
                          (0..<4).allSatisfy({ (0...1).contains(tint[$0]) }) else {
                        Issue.record("Invalid \(description) vertex \(i / 3)")
                        return
                    }
                    sum += n
                }
                if crossProduct.length < 1e-9 || dot(crossProduct, sum) <= 0 {
                    Issue.record("Invalid \(description) winding at triangle \(t / 9)")
                    return
                }
            }
        }
    }
}

@Test func theFirstLaunchAndLandingAreClearAtEveryDistance() {
    for detail in 0...2 {
        for id in 0...1 {
            let radius = radii[id]
            let data = Islands.mesh(id, radius: radius, detail: detail).data
            var tallest: Float = 0
            for i in stride(from: 0, to: data.count, by: 3) {
                let p = vector(data[i])
                guard p.y > 0 else { continue }
                if id == 0 {
                    guard (-6...2).contains(p.z), abs(p.x) < 2 else { continue }
                } else if abs(p.x) >= 3 && p.normalized().y < 0.55 {
                    // A delayed launch can reach any longitude on Frost.
                    // Leave the entire north cap open, plus the fjord mouth.
                    continue
                }
                tallest = max(tallest, p.length - radius)
            }
            // Low grass and flowers may brush a boot on Meadow. Keep the
            // wider landing area on Frost clear except for surface details.
            #expect(tallest < (id == 0 ? 0.30 : 0.06))
        }
    }
}
