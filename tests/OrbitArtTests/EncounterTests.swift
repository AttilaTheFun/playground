import Foundation
import ShakerGeometry
import Testing

@Test func nearbyWildlifeRewindsWithTheIslandAndFitsThePhoneBudget() {
    var flight = Flight()
    for input in FlightTour.inputs.prefix(480) { flight.step(input) }
    for id in PlanetID.allCases where id != .eclipse {
        let planet = flight.planet(id)
        func sample(_ t: Float, amount: Float = 1) -> [SIMD4<Float>] {
            var mesh = OrbitMesh()
            mesh.encounter(planet, time: t, amount: amount)
            return mesh.data
        }
        let first = sample(2.4)
        #expect(sample(4, amount: 0).isEmpty)
        var changed = false
        for i in 0..<24 {
            let data = sample(Float(i) / 4)
            if data != first { changed = true }
            #expect(data.count.isMultiple(of: 9) && data.count <= 160 * 9)
            for offset in stride(from: 0, to: data.count, by: 3) {
                let v = data[offset]
                let relative = Vector3(v.x, v.y, v.z) - planet.center
                let local = planet.rotation.inverse.rotate(relative)
                let limit: Float = switch id {
                case .meadow: 2.6
                case .frost: 0.1
                case .tide: 0.42
                case .ember, .chime: 3.5
                case .eclipse: 0
                }
                if id == .ember && abs(local.x) < 1.7 {
                    Issue.record("A moth strayed into Ember’s central lane")
                    return
                }
                if (id == .tide || id == .chime) && local.x * local.x + local.z * local.z < 2.2 * 2.2 {
                    Issue.record("A moving detail crossed \(id)’s polar beacon")
                    return
                }
                if !relative.finite || abs(relative.length - planet.radius) > limit {
                    Issue.record("A moving detail left \(id) at sample \(i)")
                    return
                }
            }
        }
        #expect(changed)
        #expect(sample(2.4) == first)
    }
}
