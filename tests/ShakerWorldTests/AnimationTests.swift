import ShakerWorld
import Testing
#if canImport(SwiftUI)
import SwiftUI

@MainActor @Test func swiftUITransitionsAndWorldAnimationShareAFile() {
    let transition: SwiftUI.Animation = .easeInOut
    let motion: any ShakerWorld.Animation<Float, Float> = TimeCurve<Float, Float> { $0 * 2 }
    #expect(motion.value(at: 2) == 4)
    _ = transition
}
#endif

@Test func worldRetimesGeneratedMotionThroughAnotherClock() {
    let pressure = TimeCurve<Float, Float> { Curve.smooth($0, from: 1, to: 3) }
    let halfTime = TimeCurve<Float, Int> { Float($0) / 240 }
    let height = pressure.map { 10 - 2 * $0 }.retime(halfTime)
    #expect(height.value(at: 480) == 9)
    #expect(height.value(at: 720) == 8)
    #expect(height.value(at: 120) == 10)
    #expect(Curve.smooth(0.75, from: 1, to: 0) == 0.15625)
    #expect(Curve.smooth(3.0, from: 3, to: 3) == 1)
}

@Test func worldCanScrubRecordedControlsAndBlendedKeys() throws {
    let gesture = try #require(TimeCurve(recording: [
        Timed("lift", at: 4), Timed("hold", at: 10), Timed("drop", at: 19)
    ]))
    #expect(gesture.value(at: 19) == "drop")
    #expect(gesture.value(at: 11) == "hold")
    #expect(gesture.value(at: -1) == "lift")
    let ease = try #require(TimeCurve<Float, Float>(keyframes: [
        Timed(0, at: 0), Timed(2, at: 1), Timed(-1, at: 5)
    ]) { a, b, t in a + (b - a) * t })
    #expect(ease.value(at: 3) == 0.5)
    #expect(ease.value(at: 0.5) == 1)
    #expect(ease.value(at: 1) == 2)
    #expect(ease.value(at: 6) == -1)
    #expect(ease.value(at: -2) == 0)
}

@Test func worldRejectsAmbiguousKeyTimes() {
    #expect(TimeCurve<Int, Int>(recording: []) == nil)
    #expect(TimeCurve(recording: [Timed(1, at: 2), Timed(3, at: 2)]) == nil)
    #expect(TimeCurve(recording: [Timed(1, at: 2), Timed(3, at: 1)]) == nil)
    let nan = TimeCurve<Int, Float>(keyframes: [Timed(0, at: .nan)]) { a, _, _ in a }
    #expect(nan == nil)
}

@Test func finiteKeyframesRemainInterpolableAcrossTheFloatingPointRange() throws {
    let limit = Double.greatestFiniteMagnitude
    let curve = try #require(TimeCurve<Double, Double>(keyframes: [
        Timed(0, at: -limit), Timed(1, at: limit)
    ]) { _, _, fraction in fraction })
    #expect(curve.value(at: -limit) == 0)
    #expect(curve.value(at: 0) == 0.5)
    #expect(abs(curve.value(at: limit / 2) - 0.75) <= Double.ulpOfOne)
    #expect(curve.value(at: limit) == 1)
    #expect(Curve.smooth(0, from: limit, to: -limit) == 0.5)
    #expect(Curve.smooth(limit, from: -limit, to: limit) == 1)
}
