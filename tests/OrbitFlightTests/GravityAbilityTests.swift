import Foundation
import ShakerGeometry
import ShakerWorld
import Testing

@MainActor @Test func aLiveMidairAbilityIsOneRecordedImpulsePerPress() throws {
    let world = World(clock: .init(.manual)) { SolarSystem() }
    var calls = 0
    let ability: @MainActor (Float, Float, Float, Float) -> Float = { speed, gravity, energy, airborne in
        calls += 1
        #expect(speed >= 0 && gravity > 0 && energy > 0)
        return 3 * energy * airborne
    }
    let jump = FlightInput(jump: true)
    let untouched = world.state.activating(jump, using: ability)
    #expect(untouched == jump)
    world.advance(untouched)
    for _ in 0..<110 { world.advance(.init()) }
    let current = world.state
    #expect(current.ground == nil)
    let impulse = current.activating(jump, using: ability)
    #expect(impulse.airImpulse == 3 && impulse.boost == nil)
    var coasting = current
    coasting.step(jump)
    world.advance(impulse)
    #expect(dot(world.state.velocity - coasting.velocity, current.forward) > 2.97)
    for _ in 0..<6 {
        let held = world.state.activating(jump, using: ability)
        #expect(held.airImpulse == nil)
        world.advance(held)
    }
    #expect(calls == 2)
    let copy = World(clock: .init(.manual)) { SolarSystem() }
    try copy.load(FlightArchive.read(FlightArchive(world.recording).data()))
    copy.seek(to: world.tick)
    #expect(copy.state == world.state)
}

@MainActor @Test func invalidAndZeroAbilitiesLeaveOldControlsIntact() {
    var state = Flight()
    let jump = FlightInput(jump: true)
    #expect(state.activating(jump, using: gravityV1) == jump)
    for invalid: Float in [.nan, .infinity, -13, 12.01] {
        #expect(state.activating(jump, using: { _, _, _, _ in invalid }) == jump)
    }
    let takeoff = state.activating(jump, using: { _, _, _, air in 2 * (1 - air) })
    #expect(takeoff.boost == 2 && takeoff.airImpulse == nil)
    state.step(jump)
    for _ in 0..<257 { state.step(.init()) }
    state.step(state.activating(jump, using: { _, _, _, _ in 0.01 }))
    for _ in 0..<13 { state.step(.init()) }
    #expect(state.ground == .frost)
}
