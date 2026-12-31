import Foundation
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

@Test func takingControlBranchesBeforeTheFirstNewFrame() throws {
    let world = World { CounterScene() }
    for tick in 0..<720 { world.advance(tick < 240 ? 1 : 3) }
    world.seek(to: 240)
    let original = world.branch()
    #expect(world.recording.duration == 240)
    #expect(world.recording.input(at: 240) == nil)
    #expect(world.recording.controls.count == 1)
    #expect(world.tick == 240)
    #expect(world.state.count == 240)
    #expect(original.duration == 720)
    #expect(original.input(at: 240) == 3)
    // Immediate seek, then go past a checkpoint from the discarded future.
    world.seek(to: 720)
    #expect(world.tick == 240)
    #expect(world.advance(at: 123) { 2 } == 0)
    for _ in 0..<280 { world.advance(2) }
    world.seek(to: 0)
    world.seek(to: 520)
    #expect(world.state.count == 800)
    try world.load(original)
    world.seek(to: original.duration)
    #expect(world.state.count == 1680)
    world.seek(to: 0)
    #expect(world.branch().duration == 720)
    #expect(world.recording.duration == 0)
    #expect(world.recording.controls.isEmpty)
    try world.load(world.recording)
}

@Test func aTakeMustStartAtZeroAndMoveStrictlyForward() {
    for times in [[1], [0, 1, 1], [0, 3, 2], [0, 4], []] {
        #expect(throws: RecordingError.incompatible) {
            try Recording(initial: CounterScene.Counter(), duration: 4, controls: times.map { Timed(1, at: $0) })
        }
    }
}

@Test func decodingValidatesTheExistingWireFormatBeforeReplay() throws {
    typealias Take = Recording<CounterScene.Counter>
    let bytes = Data(#"{"controls":[{"time":0,"value":2},{"time":2,"value":-1}],"duration":5,"initial":{"count":4},"rate":120}"#.utf8)
    let decoder = JSONDecoder()
    let take = try decoder.decode(Take.self, from: bytes)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    #expect(try encoder.encode(take) == bytes)
    let world = World { CounterScene() }
    try world.load(take)
    world.seek(to: .max)
    #expect(world.state.count == 5)
    for (rate, duration, times) in [
        (60, 5, [0]), (120, -1, []), (120, 0, [0]), (120, 5, []),
        (120, 5, [1]), (120, 5, [0, 0]), (120, 5, [0, 2, 1]), (120, 5, [0, 5]),
    ] {
        let controls = times.map { #"{"time":\#($0),"value":1}"# }.joined(separator: ",")
        let invalid = #"{"initial":{"count":0},"controls":[\#(controls)],"rate":\#(rate),"duration":\#(duration)}"#
        #expect(throws: RecordingError.incompatible) {
            try decoder.decode(Take.self, from: Data(invalid.utf8))
        }
    }
}

@Test func liveClockMatchesManualTicksAtDifferentOriginsAndDisplayRates() {
    let rate = CounterScene.Counter.tickRate
    let duration = 5_305
    let seconds = Double(duration) / Double(rate)
    for start in [0.0, 578_590, 1_701_360_000] {
        for fps in [10, 15, 30, 60, 90, 120, 144] {
            let world = World { CounterScene() }
            var missed = 0
            for frame in 0...Int((seconds * Double(fps)).rounded(.up)) {
                let time = start + min(seconds, Double(frame) / Double(fps))
                world.advance(at: time) { 1 }
                world.advance(at: time) { -1 }
                if world.tick != min(duration, frame * rate / fps) { missed += 1 }
            }
            #expect(missed == 0, "origin \(start), display \(fps) Hz")
            #expect(world.tick == duration && world.state.count == duration)
        }
    }
}

@Test func aPauseDropsTheBacklogAndSeekingResetsFractionalTicks() throws {
    let world = World { CounterScene() }
    var samples = 0
    func input() -> Int {
        samples += 1
        return 1
    }
    #expect(world.advance(at: .nan, input: input) == 0)
    #expect(world.advance(at: 10, input: input) == 0)
    #expect(world.advance(at: 9, input: input) == 0)
    #expect(world.advance(at: 10.005, input: input) == 0)
    world.seek(to: 0)
    #expect(world.advance(at: 20, input: input) == 0)
    #expect(world.advance(at: 20.005, input: input) == 0)
    #expect(world.advance(at: 20.010, input: input) == 1)
    #expect(world.advance(at: .greatestFiniteMagnitude, input: input) == 12)
    #expect(samples == 13)
    world.restore(.init(count: 7))
    #expect(world.advance(at: -.greatestFiniteMagnitude, input: input) == 0)
    #expect(world.advance(at: .greatestFiniteMagnitude, input: input) == 12)
    #expect(world.state.count == 19 && world.recording.duration == 12)
    try world.load(world.recording)
    #expect(world.advance(at: 1, input: input) == 0)
    #expect(world.tick == 0 && world.state.count == 7)
    #expect(samples == 25)
}

@Test func aCallbackCanPauseOrReplaceTheTimelineDuringCatchUp() {
    let world = World { CounterScene() }
    world.advance(at: 0) { 1 }
    let ticks = world.advance(at: 1, didAdvance: { state in
        if state.count == 2 { world.resynchronize() }
    }) { 1 }
    #expect(ticks == 2 && world.tick == 2)
    #expect(world.advance(at: 5) { 1 } == 0)
    let cancelled = world.advance(at: 6) {
        world.restore(.init(count: 10))
        return 99
    }
    #expect(cancelled == 0 && world.state.count == 10)
    #expect(world.tick == 0 && world.recording.controls.isEmpty)
}

@Test func replayAcrossCheckpointsCanBranchOntoAnAlreadyHeldInput() throws {
    let world = World(clock: .init(.manual)) { CounterScene() }
    #expect(world.advance(at: 0) { 1 } == 0)
    #expect(world.advance(at: 30) { 1 } == 0)
    var counts = [0]
    for tick in 0..<1_021 {
        world.advance([1, -2, 3, 4, 5][tick / 240])
        counts.append(world.state.count)
    }
    let original = world.recording
    try world.load(original)
    for target in [1_021, 479, 960, 719, 720, 0, 480] {
        world.seek(to: target)
        #expect(world.state.count == counts[target])
    }
    for _ in 0..<650 { world.advance(-2) }
    #expect(world.recording.controls == [Timed(1, at: 0), Timed(-2, at: 240)])
    world.seek(to: .min)
    #expect(world.tick == 0 && world.state.count == 0)
    for target in [960, 480, 720, 1_130] {
        world.seek(to: target)
        #expect(world.state.count == counts[480] - (target - 480) * 2)
    }
    try world.load(original)
    world.seek(to: .max)
    #expect(world.state.count == counts.last && world.tick == 1_021)
}
