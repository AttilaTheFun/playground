import ShakerWorld
import Testing

private struct ClipWithEcho: Audio {
    var body = RecordedAudio([[1, 0]]).applying(StereoEcho(frames: 2, feedback: 0.5, level: 0.5))
}

@Test func worldMixesGeneratedAndRecordedFramesWithoutRestartingTheClock() {
    let envelope = TimeCurve<Float, Int> { Curve.smooth(Float($0) / 2) }
    let tone = GeneratedAudio(state: 0) { index in
        defer { index += 1 }
        return StereoFrame(repeating: envelope.value(at: index))
    }
    var source = tone.mixed(with: RecordedAudio([[0.5, -0.5], [0, -0.5]])).applying(StereoLevel(gain: 0.5))
    #expect(source.sample() == [0.25, -0.25])
    #expect(source.sample() == [0.25, 0])
    #expect(source.sample() == [0.5, 0.5])
    var replay = tone
    #expect(replay.sample() == .zero)
}

@Test func worldStereoEchoKeepsItsHistoryWhenAClipFinishes() {
    var source = ClipWithEcho()
    #expect(source.sample() == [1, 0])
    #expect(source.sample() == .zero)
    var copy = source
    #expect(source.sample() == [0, 0.5])
    #expect(source.sample() == .zero)
    #expect(source.sample() == [0.25, 0])
    #expect(copy.sample() == [0, 0.5])

    var repaired = RecordedAudio([[.nan, 1]]).applying(StereoEcho(frames: 1, feedback: 0.5, level: 0.5))
    _ = repaired.sample()
    #expect(repaired.sample() == [0.5, 0])
    #expect(repaired.sample() == [0, 0.25])
}

@Test func worldAppliesEqualPowerPanAndProtectsPCMChannels() {
    let left = StereoLevel(pan: -1).process(.one)
    #expect(left.y == 0 && abs(left.x * left.x - 2) < 0.0001)
    var source = RecordedAudio([[.nan, 1.1], [.infinity, -1.1], [0.5, -0.5]])
    var pcm: [Int16] = []
    source.renderPCM16(frames: 1, into: &pcm)
    source.renderPCM16(frames: 3, into: &pcm)
    #expect(pcm == [0, 32767, 0, -32767, 16383, -16383, 0, 0])
}

@Test func oppositeFinitePeaksCannotPoisonTheDelayLine() {
    let peak = Float.greatestFiniteMagnitude
    var echo = StereoEcho(frames: 1, feedback: 0, level: 1)
    #expect(echo.process([peak, 0]) == [peak, 0])
    #expect(echo.process([-peak, 0]) == [-peak, peak])
    #expect(echo.process(.zero) == [0, -peak])
    #expect(echo.process([1, 0]) == [1, 0])
    #expect(echo.process(.zero) == [0, 1])

    var damped = StereoEcho(frames: 1, feedback: 0, level: 1, brightness: 0.5)
    _ = damped.process([peak, 0])
    _ = damped.process([-peak, 0])
    #expect(damped.process(.zero) == [0, -peak / 4])
}
