import Foundation
import ShakerGeometry
import Testing

private func bounds(_ pose: PilotPose) -> Bounds {
    let m = Pilot.mesh(pose)
    var result = Bounds([m.data[0].x, m.data[0].y, m.data[0].z])
    var valid = true
    for i in stride(from: 0, to: m.data.count, by: 3) {
        let p = m.data[i]
        let n = m.data[i + 1]
        let point = Vector3(p.x, p.y, p.z)
        let normal = Vector3(n.x, n.y, n.z)
        valid = valid && point.finite && abs(normal.lengthSquared - 1) < 0.0001
        result.include(point)
    }
    #expect(valid)
    #expect(m.count <= 2200 * 3)
    #expect(m.count.isMultiple(of: 3))
    return result
}

@Test func orbitGaitAndLandingKeepTheSolesOnTheSurface() {
    let idle = bounds(PilotPose())
    #expect(abs(idle.size.y - 1.38) < 0.015)
    for i in 0..<16 {
        let angle = Float(i) * .pi / 8
        let stride = bounds(PilotPose(time: angle, speed: 5.8, stride: angle, lean: cos(angle)))
        #expect(abs(stride.minimum.y) < 0.0001)
    }
    let impact = bounds(PilotPose(landingAge: 0.10))
    #expect(impact.maximum.y < idle.maximum.y - 0.09)
    #expect(abs(impact.minimum.y) < 0.0001)
}

@Test func orbitPilotCanSeekWithoutLeakingPoseOrScarfState() {
    let flight = PilotPose(time: 1.23, speed: 11, airTime: 0.38)
    var mesh = Pilot.mesh(flight)
    let expected = mesh.data
    Pilot.mesh(PilotPose(time: 4, speed: 2, aim: 1), into: &mesh)
    #expect(mesh.data != expected)
    Pilot.mesh(flight, into: &mesh)
    #expect(mesh.data == expected)
    let push = bounds(PilotPose(airTime: 0.11, lean: -1))
    #expect(push.minimum.y > 0)
    let glide = bounds(PilotPose(airTime: 1.2))
    #expect(glide.size.x > 1.1)
    #expect(bounds(PilotPose(aim: 1)).minimum.z < bounds(PilotPose()).minimum.z - 0.05)
}

private func projectorCenter(_ pose: PilotPose) -> Vector3 {
    // The right gauntlet is the last part attached while grounded.
    let points = Pilot.mesh(pose).data.suffix(PilotSuit.projector.data.count)
    var center = Vector3.zero
    for i in stride(from: points.startIndex, to: points.endIndex, by: 3) {
        let p = points[i]
        center += Vector3(p.x, p.y, p.z)
    }
    return center / Float(points.count / 3)
}

@Test func theCourierBalancesOnIceAndReboundsOnWaterWithoutOverridingAim() {
    let ice = projectorCenter(PilotPose(landingAge: 0.18, ground: .frost))
    let rock = projectorCenter(PilotPose(landingAge: 0.18, ground: .ember))
    #expect(ice.x > rock.x + 0.1 && ice.y > rock.y + 0.2)
    let dip = projectorCenter(PilotPose(landingAge: 0.15, ground: .tide))
    let rebound = projectorCenter(PilotPose(landingAge: 0.32, ground: .tide))
    #expect(rebound.y > dip.y + 0.15)
    let aimed = projectorCenter(PilotPose(landingAge: 0.18, ground: .frost, aim: 1))
    #expect(aimed.z < -0.32 && aimed.x < ice.x - 0.2)
}

@Test func landingPosesCanBeSampledOutOfOrderWithNoExtraGeometry() {
    #expect(bounds(PilotPose(landingAge: 0, ground: .frost)).size.x > 1.1)
    let contact = Pilot.mesh(PilotPose(landingAge: 0, ground: .frost))
    let idle = Pilot.mesh(PilotPose())
    for id in [PlanetID.meadow, .frost, .tide, .ember, .chime] {
        #expect(Pilot.mesh(PilotPose(landingAge: 0, ground: id)).data == contact.data)
        let pose = PilotPose(landingAge: 0.18, ground: id)
        let saved = Pilot.mesh(pose)
        #expect(saved.count == idle.count)
        for age: Float in [0, 0.10, 0.18, 0.32, 0.44, 0.64] {
            #expect(abs(bounds(PilotPose(landingAge: age, ground: id)).minimum.y) < 0.0001)
        }
        #expect(Pilot.mesh(PilotPose(landingAge: 0.64, ground: id)).data == idle.data)
        #expect(Pilot.mesh(pose).data == saved.data)
    }
}

@Test func theTitleWaveSettlesIntoTheUsualPoseEvenWhenInterrupted() {
    func hand(_ phase: Float, intro: Float = 1) -> Vector3 {
        projectorCenter(PilotPose(intro: intro, titleTime: phase))
    }
    let raised = hand(0.74)
    #expect(raised.y > hand(0).y + 0.55)
    #expect(hand(1.0).x > raised.x + 0.08)
    #expect(abs(bounds(PilotPose(intro: 1, titleTime: 1)).minimum.y) < 0.0001)
    var previous = raised
    for i in 1...30 {
        let lowering = hand(0.74, intro: 1 - Float(i) / 30)
        #expect((previous - lowering).length < 0.05)
        previous = lowering
    }
    #expect(Pilot.mesh(PilotPose(titleTime: 0.74)).data == Pilot.mesh(PilotPose()).data)
}
