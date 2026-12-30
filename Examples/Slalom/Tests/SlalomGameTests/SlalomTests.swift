import Testing
#if SWIFT_PACKAGE
@testable import Slalom
#endif

@Test func repeatedGateRun() {
    var run = Run(phase: 0, score: 0, x: 0, speed: 0, distance: 0, gate: 0, time: 0, flash: 0)
    run = step(run, 0, 180, 2)
    for _ in 0..<90 { run = step(run, 1 / 60, 180, 1) }
    #expect(run.phase == 1)
    #expect(run.score == 1)
    #expect(run.x == 180)
    let marks = drawFrame(run)
    #expect(marks.count == 155)
    #expect(marks.first?.ink == 0xFFAD83)
    for _ in 0..<90 { run = step(run, 1 / 60, 180, 1) }
    #expect(run.phase == 2)
    #expect(run.score == 1)
    run = step(run, 0, 180, 2)
    #expect(run.phase == 1)
    #expect(run.score == 0)
    #expect(run.distance == 0)
}
