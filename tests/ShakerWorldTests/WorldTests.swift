import ShakerWorld
import Testing

private struct CounterScene: Entity {
    struct Counter: Simulation {
        static let tickRate = 120
        var count = 0
        mutating func step(_ delta: Int) { count += delta }
    }
    let body = Counter()
}

@Test func independentWorldsNeverDoubleStepAtAnIdenticalTimestamp() throws {
    let a = World { CounterScene() }
    let b = World { CounterScene() }
    var output: [Int] = []
    #expect(a.advance(at: 0) { 2 } == 0)
    #expect(a.advance(at: 1.0 / 60, didAdvance: { output.append($0.count) }) { 2 } == 2)
    #expect(a.advance(at: 1.0 / 60) { 5 } == 0)
    #expect(a.advance(at: .infinity) { 8 } == 0)
    #expect(output == [2, 4])
    #expect(b.state.count == 0)
    #expect(a.advance(at: 10) { 1 } == 12)
    a.resynchronize()
    #expect(a.advance(at: 20) { 1 } == 0)
    #expect(a.state.count == 16)
}

@Test func scrubbingCanReadHeldValuesAndLeaveTheFirstTakeUntouched() throws {
    let a = World { CounterScene() }
    for tick in 0..<1200 { a.advance(tick < 250 ? 1 : 3) }
    let copy = a.recording
    #expect(copy.controls.count == 2)
    #expect(copy.input(at: -1) == nil)
    #expect(copy.input(at: 249) == 1)
    #expect(copy.input(at: 250) == 3)
    #expect(copy.input(at: 1200) == nil)
    a.seek(to: 250)
    a.advance(9)
    #expect(a.state.count == 259)
    #expect(a.recording.duration == 251)
    #expect(copy.duration == 1200)
    try a.load(copy)
    for tick in [249, 250, 251, 1199, 719, 0, 1200] {
        a.seek(to: tick)
        #expect(a.state.count == min(250, tick) + max(0, tick - 250) * 3)
    }
}

@Test func aTakeMustStartAtZeroAndMoveStrictlyForward() {
    for times in [[1], [0, 1, 1], [0, 3, 2], [0, 4], []] {
        #expect(throws: RecordingError.incompatible) {
            try Recording(initial: CounterScene.Counter(), duration: 4, controls: times.map { Timed(1, at: $0) })
        }
    }
}
