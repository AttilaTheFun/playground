import Foundation
import ShakerGeometry
import ShakerScene
import Testing

@Test func orbitClipPlanesKeepIntersectionsAtEveryEdgeAndHaveNoFarCutoff() {
    var camera = Camera(eye: .zero, target: [0, 0, -1], verticalFOV: .pi / 2)
    let square = OrbitFrustum(camera, width: 400, height: 400)
    for axis: Vector3 in [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0]] {
        // A unit sphere grazes a 45° plane sqrt(2) beyond the point cutoff.
        let edge = Vector3(0, 0, -10) + axis * (10 + Float(2).squareRoot())
        #expect(square.intersects(edge, radius: 1))
        #expect(!square.intersects(edge + axis * 0.01, radius: 1))
    }
    #expect(square.intersects([0, 0, 0.96], radius: 1))
    #expect(!square.intersects([0, 0, 0.97], radius: 1))
    #expect(square.intersects([0, 0, -10000], radius: 1))

    let side = Vector3(9, 0, -10)
    #expect(!OrbitFrustum(camera, width: 390, height: 844).intersects(side, radius: 1))
    #expect(OrbitFrustum(camera, width: 1920, height: 1080).intersects(side, radius: 1))
    camera.verticalFOV = 0.3
    #expect(!OrbitFrustum(camera, width: 1920, height: 1080).intersects(side, radius: 1))
    camera.target = side
    #expect(OrbitFrustum(camera, width: 390, height: 844).intersects(side, radius: 1))
}

@Test func anOutwardViewFromInsideEmbersTunnelKeepsTheRoofAtEveryDetail() {
    var body = Flight().planet(.ember)
    body.advance(13)
    let outward = body.rotation.rotate(EmberStrip.outward(1.35))
    let eye = body.center + outward * (body.radius + EmberStrip.height - 0.4)
    let camera = Camera(eye: eye, target: eye + outward, verticalFOV: 0.6)
    let shot = OrbitFrustum(camera, width: 390, height: 844)
    #expect(!shot.intersects(body.center, radius: body.radius + 3))
    for detail in 0...2 {
        let mesh = Islands.mesh(body.id.rawValue, radius: body.radius, detail: detail)
        let radius = mesh.enclosingRadius
        #expect(radius > body.radius + EmberStrip.height)
        #expect(shot.intersects(body.center, radius: radius))
    }
}

@Test func rotatingIslandEffectsStayWithinTheirOwnBoundsEvenOutsideTheGroundMesh() {
    for var body in FlightPlanet.system where body.id != .eclipse {
        for i in 0..<96 {
            body.advance(0.43)
            for distance: Float in [0, 12, 15, 22] {
                var mesh = OrbitMesh()
                mesh.islandAccents(body.id.rawValue, radius: body.radius, center: .zero,
                                   rotation: body.rotation, distance: distance, time: Float(i) * 0.43)
                let limit = OrbitMesh.accentRadius(body, distance: distance)
                if mesh.enclosingRadius > limit {
                    Issue.record("An animated \(body.id) detail exceeded its bound at sample \(i), distance \(distance)")
                    return
                }
            }
        }
    }
}

@Test func skippingDistantAnimationsDoesNotChangeTheNearestEncounter() {
    let flight = Flight()
    let away = Camera(eye: [0, 0, 80], target: [0, 0, 81])
    var filtered = OrbitMesh(), expected = OrbitMesh(), full = OrbitMesh()
    filtered.animatingIslands(flight, time: 1, frustum: OrbitFrustum(away, width: 390, height: 844))
    expected.encounter(flight.planet(.meadow), time: 1, amount: 1)
    full.animatingIslands(flight, time: 1)
    #expect(filtered.count > 0 && filtered.count < full.count)
    #expect(filtered.data == expected.data)
}

@Test func omittingEveryPadStillLeavesAirborneGuidance() {
    let flight = Flight()
    let away = OrbitFrustum(Camera(eye: [0, 0, 80], target: [0, 0, 81]), width: 390, height: 844)
    var pads = OrbitMesh(), hidden = OrbitMesh(), airborne = OrbitMesh(), full = OrbitMesh()
    pads.markers(flight, time: 1, intro: 1)
    hidden.markers(flight, time: 1, intro: 1, frustum: away)
    airborne.markers(flight, time: 1, intro: 0, frustum: away)
    full.markers(flight, time: 1, intro: 0)
    #expect(hidden.count == 0 && pads.count > 0 && airborne.count > 0)
    #expect(full.count == pads.count + airborne.count)
}

/// Direct clip-space reference, independent of the sphere tests. Keep even a
/// triangle with three offscreen vertices unless all three fail the same plane.
private func potentiallyVisible(_ mesh: OrbitMesh, _ camera: Camera, width: Int, height: Int) -> [SIMD4<Float>] {
    let f = 1 / tan(camera.verticalFOV * 0.5)
    let horizontal = f * Float(height) / Float(width)
    let right = camera.right, up = camera.vertical, forward = camera.forward
    func outside(_ p: SIMD4<Float>) -> Int {
        let v = Vector3(p.x, p.y, p.z) - camera.eye
        let x = dot(v, right) * horizontal, y = dot(v, up) * f, z = dot(v, forward)
        var mask = z < 0.04 ? 1 : 0
        if x < -z { mask |= 2 }
        if x > z { mask |= 4 }
        if y < -z { mask |= 8 }
        if y > z { mask |= 16 }
        return mask
    }
    let data = mesh.data
    var result: [SIMD4<Float>] = []
    for i in stride(from: 0, to: data.count, by: 9) {
        if outside(data[i]) & outside(data[i + 3]) & outside(data[i + 6]) == 0 {
            result.append(contentsOf: data[i..<(i + 9)])
        }
    }
    return result
}

@Test func portraitFlightAndDirectorFilmKeepEveryPotentiallyVisibleAnimatedTriangle() {
    var flight = Flight()
    var skipped = 0
    for input in FlightTour.inputs {
        flight.step(input)
        guard flight.tick.isMultiple(of: 120) else { continue }
        let t = flight.localTime
        func frame(_ frustum: OrbitFrustum?) -> OrbitMesh {
            var mesh = OrbitMesh()
            mesh.animatingIslands(flight, time: t, frustum: frustum)
            mesh.markers(flight, time: t, intro: 0, frustum: frustum)
            return mesh
        }
        let full = frame(nil)
        for (w, h) in [(390, 844), (1920, 1080)] {
            let aspect = Float(w) / Float(h)
            let camera = w < h
                ? FollowCamera.shot(flight, aspect: aspect, intro: 0, pitch: 0, time: t)
                : CinematicCamera.shot(state: flight, aspect: aspect)
            let filtered = frame(OrbitFrustum(camera, width: w, height: h))
            skipped += full.count - filtered.count
            if potentiallyVisible(full, camera, width: w, height: h) !=
                potentiallyVisible(filtered, camera, width: w, height: h) {
                Issue.record("A visible triangle changed at tick \(flight.tick) in the \(w) × \(h) shot")
                return
            }
        }
    }
    #expect(skipped > 0)
}
