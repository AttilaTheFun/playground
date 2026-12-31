import Foundation
import ShakerGeometry
import Testing

@Test func tenCircularOrbitsConserveRadiusThenBrakingReturnsToTheSurface() {
    var flight = Flight()
    // Isolate one field to compare the real integrator to v² = μ / r.
    for index in flight.planets.indices {
        flight.planets[index].orbitRadius = 0
        if index != PlanetID.meadow.rawValue { flight.planets[index].gravity = 0 }
    }
    let body = flight.planet(.meadow)
    let radius: Float = 10
    let speed = (body.gravity * body.radius * body.radius / radius).squareRoot()
    flight.ground = nil
    flight.position = [0, radius, 0]
    flight.velocity = [speed, 0, 0]
    flight.forward = [1, 0, 0]
    var radiusError: Float = 0
    var speedError: Float = 0
    let period = 2 * Float.pi * radius / speed
    for _ in 0..<Int((10 * period / Flight.dt).rounded()) {
        flight.step(.init())
        radiusError = max(radiusError, abs(flight.position.length - radius))
        speedError = max(speedError, abs(flight.velocity.length - speed))
    }
    #expect(flight.orbiting == .meadow && flight.ground == nil && flight.failures == 0)
    #expect(radiusError < 0.003 && speedError < 0.003)
    #expect((flight.position - Vector3(0, radius, 0)).length < 0.1)
    for _ in 0..<360 where flight.ground == nil { flight.step(.init(move: [0, -1])) }
    #expect(flight.ground == .meadow && flight.orbiting == nil && flight.failures == 0)
}

@Test func anEscapeReportsTheMissAndRestoresTheLastLaunch() {
    var flight = Flight()
    flight.step(.init(jump: true, boost: -20))
    var sawDrift = false
    for _ in 0..<1500 where flight.ground == nil {
        flight.step(.init(move: [-1, 0]))
        sawDrift = sawDrift || flight.drifting
    }
    #expect(sawDrift && flight.lastLoss == .drift && flight.failures == 1)
    #expect(flight.ground == .meadow && flight.canLaunch && flight.recoveryHint != nil)
    for _ in 0..<260 { flight.step(.init()) }
    #expect(flight.recoveryHint == nil && flight.hint == "Jump to Frost")
}

@Test func aShortAttractionPulseCarriesAFreeJumpAroundEmber() {
    var flight = Flight()
    for sample in FlightTour.inputs.prefix(3182) { flight.step(sample) }
    let back = SIMD2<Float>(0, -1)
    for _ in 0..<635 { flight.step(.init(move: back)) }
    #expect(flight.ground == .ember && !flight.canLaunch)
    flight.step(.init(move: back, jump: true))
    #expect(!flight.guided)

    // Count signed turns in the original orbital plane, about the planet's
    // moving center. Oscillating or turning the camera cannot earn a lap.
    let body = flight.planet(.ember)
    let axis = cross(flight.position - body.center, flight.velocity - body.velocity).normalized()
    var direction = (flight.position - body.center).normalized()
    var turn: Float = 0
    var radius: Float = 0
    var minimumProjection: Float = 1
    var duration = 0
    var orbitalTicks = 0
    for tick in 0..<2200 where flight.ground == nil {
        let pulse = (800..<810).contains(tick)
        flight.step(.init(move: tick < 75 ? back : .zero, action: pulse, tool: pulse ? .attract : nil))
        let offset = flight.position - flight.planet(.ember).center
        let projected = offset - axis * dot(axis, offset)
        let next = projected.normalized()
        turn += atan2(dot(axis, cross(direction, next)), dot(direction, next))
        direction = next
        radius = max(radius, offset.length)
        minimumProjection = min(minimumProjection, projected.length / offset.length)
        duration += 1
        if flight.orbiting == .ember { orbitalTicks += 1 }
    }
    #expect(orbitalTicks > 960 && duration > 1500)
    #expect(radius < 2 * body.radius && minimumProjection > 0.2)
    #expect(turn > 2 * .pi && flight.ground == .ember && flight.failures == 0)
}
