import Foundation
import ShakerGeometry
import Testing

@Test func aRepulsionBurstIsStrongerAndShorterThanAttraction() {
    var pull = Flight(), push = Flight()
    pull.step(.init(action: true, tool: .attract))
    push.step(.init(action: true, tool: .repel))
    #expect(pull.ground == nil && push.ground == nil)
    #expect(dot(pull.toolAcceleration, pull.normal) > 18)
    #expect(dot(push.toolAcceleration, push.normal) > 30)
    #expect(push.velocity.y > pull.velocity.y)
    for _ in 0..<60 {
        pull.step(.init(action: true))
        push.step(.init(action: true))
    }
    #expect(push.energy == 0 && push.toolTarget == nil && push.toolAcceleration == .zero)
    #expect(pull.energy > 0.5 && pull.toolTarget != nil)
}

@Test func theAnchorRidesTheWorldAndCanBrakeAFreeJump() {
    var flight = Flight()
    for _ in 0..<176 { flight.step(.init(move: [-1, 0])) }
    let body = flight.planet(.meadow)
    let local = body.rotation.inverse.rotate(flight.position - body.center)
    for _ in 0..<160 { flight.step(.init(move: [0, 1], action: true, tool: .anchor)) }
    let moved = flight.planet(.meadow)
    #expect((flight.position - moved.center - moved.rotation.rotate(local)).length < 0.001)
    #expect(flight.ground == .meadow && flight.speed == 0 && flight.energy == 1)
    flight.step(.init(jump: true))
    let speed = flight.speed
    for _ in 0..<38 { flight.step(.init(action: true, tool: .anchor)) }
    #expect(flight.speed < speed * 0.4 && flight.energy < 1)
}

@Test func theTetherPullsOnlyWhenStretchedAndReleasesWithoutResettingVelocity() throws {
    var flight = Flight()
    flight.step(.init(action: true, tool: .tether))
    let target = try #require(flight.toolTarget)
    let length = try #require(flight.tetherLength)
    #expect(length > 0 && length < (target - flight.position).length)
    #expect(dot(flight.toolAcceleration, target - flight.position) > 0)
    var slack = flight
    slack.tetherLength = length * 3
    slack.step(.init(action: true))
    #expect(slack.toolAcceleration == .zero)
    for _ in 0..<30 { flight.step(.init(action: true)) }
    let before = flight.velocity
    flight.step(.init())
    #expect(flight.tetherLength == nil && flight.toolTarget == nil)
    #expect((flight.velocity - before).length < 0.1 && flight.speed > 2)
}
