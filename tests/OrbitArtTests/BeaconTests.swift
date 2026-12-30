import Foundation
import ShakerGeometry
import Testing

private func chimeMesh(_ flight: Flight, release: Float = 0) -> OrbitMesh {
    var mesh = OrbitMesh()
    let body = flight.planet(release > 0 ? flight.checkpoint : flight.goal)
    mesh.beaconBell(flight, on: body, time: flight.localTime, approach: 1, release: release)
    return mesh
}

@Test func theBellShowsTheActualPullAndRingingWindow() throws {
    var flight = Flight()
    var pearl: Flight?, ready: Flight?
    for sample in FlightTour.inputs {
        flight.step(sample)
        if flight.objective == .pearl && flight.pearlCharge > 0.4 { pearl = flight }
        if flight.chimeReady { ready = flight; break }
    }
    var pull = try #require(pearl)
    let charged = chimeMesh(pull)
    pull.pearlCharge = 0
    #expect(charged.count > chimeMesh(pull).count)
    var ring = try #require(ready)
    let prompt = chimeMesh(ring)
    ring.actionLock = true
    #expect(prompt.count > chimeMesh(ring).count)
    #expect(max(charged.count, prompt.count) < 420 * 3)
}

@Test func eachBellReleasesOneOfTheDawnFlockAndRewindsWithTheCamera() throws {
    var flight = Flight()
    var seen: [PlanetID] = []
    for sample in FlightTour.inputs {
        flight.step(sample)
        guard flight.canLaunch, flight.checkpoint != .meadow,
              (1.10...1.12).contains(flight.revealTime), !seen.contains(flight.checkpoint) else { continue }
        seen.append(flight.checkpoint)
        let bird = chimeMesh(flight, release: 2 - flight.revealTime)
        let dye = flight.checkpoint.voiceColor
        #expect(bird.count > 0 && bird.count < 32 * 3)
        #expect(bird.data.contains { $0.x == dye.x && $0.y == dye.y && $0.z == dye.z })
        #expect(chimeMesh(flight, release: 2).data.isEmpty)

        // Check a saved take, including the actual marker call, so the
        // animation cannot depend on rendering all preceding frames.
        let replay = try JSONDecoder().decode(Flight.self, from: JSONEncoder().encode(flight))
        var a = OrbitMesh(), b = OrbitMesh()
        a.markers(flight, time: flight.localTime, intro: 0)
        b.markers(replay, time: replay.localTime, intro: 0)
        #expect(a.data == b.data)
        #expect(a.data.contains { $0.x == dye.x && $0.y == dye.y && $0.z == dye.z })
        for aspect: Float in [390 / 844, 390 / 670] {
            let lens = FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: flight.localTime)
            var center = Vector3.zero
            for i in stride(from: 0, to: bird.data.count, by: 3) {
                let p = bird.data[i]
                center += Vector3(p.x, p.y, p.z)
            }
            let ray = center / Float(bird.count) - lens.eye
            let k = 0.5 / (dot(ray, lens.forward) * tan(lens.verticalFOV * 0.5))
            let x = 0.5 + k * dot(ray, lens.right) / aspect
            let y = 0.5 - k * dot(ray, lens.vertical)
            #expect((0.1...0.90).contains(x))
            #expect((0.23...0.46).contains(y))
        }
    }
    #expect(seen == [.frost, .tide, .ember, .chime])
}

@Test func bothJourneysFitTheOriginalMarkerBudget() {
    var peak = 0
    for route in [FlightTour.inputs, FlightTour.countermelody] {
        var flight = Flight()
        for input in route {
            flight.step(input)
            guard flight.tick.isMultiple(of: 48) || flight.chimeReady else { continue }
            var mesh = OrbitMesh()
            mesh.markers(flight, time: flight.localTime, intro: 0)
            peak = max(peak, mesh.count / 3)
            guard mesh.data.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }) else {
                Issue.record("A beacon vertex was invalid at tick \(flight.tick)")
                return
            }
        }
    }
    #expect(peak <= 2228)
}
