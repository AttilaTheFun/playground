import ShakerMedia
import Testing

private func recording() -> AuditionTransport {
    AuditionTransport(sampleRate: 48_000, frameCount: 100, versionCount: 3)
}

@Test func auditionDragSetsAnExclusiveLoopAndClickClearsIt() {
    var track = recording()
    #expect(track.selection == nil)
    #expect(track.playbackRange == 0..<100)
    track.select(from: 20, to: 40)
    #expect(track.selection == 20..<40)
    #expect(track.caret == 40 && track.playhead == 20)
    #expect(!track.isPlaying)
    track.play()
    track.advance(frames: 19)
    #expect(track.playhead == 39)
    track.advance(frames: 1)
    #expect(track.playhead == 20)
    track.select(from: 40, to: 20)
    #expect(track.isPlaying && track.playbackRange == 20..<40)
    track.advance(frames: 86)
    #expect(track.playhead == 26 && track.caret == 20)
    track.select(from: 55, to: 55)
    #expect(track.selection == nil && track.playhead == 55)
    track.advance(frames: 8)
    #expect(track.playhead == 63 && track.caret == 63)
    track.move(by: -3, extending: true)
    #expect(track.selection == 60..<63)
}

@Test func auditionShiftArrowsCrossAndShrinkAroundTheOriginalAnchor() {
    var track = recording()
    track.seek(to: 40)
    track.move(by: 20, extending: true)
    track.play()
    track.advance(frames: 7)
    #expect(track.playhead == 47 && track.caret == 60)
    track.move(by: -5, extending: true)
    #expect(track.selection == 40..<55)
    track.move(by: -25, extending: true)
    #expect(track.selection == 30..<40)
    #expect(track.caret == 30 && track.playhead == 30)
    track.move(by: 10, extending: true)
    #expect(track.selection == nil && track.caret == 40)
    track.move(by: 15, extending: true)
    #expect(track.selection == 40..<55)
    track.move(by: -5)
    #expect(track.selection == nil && track.caret == 40)
    track.select(from: 65, to: 32)
    track.move(by: -7, extending: true)
    #expect(track.selection == 25..<65)
    track.move(by: 9)
    #expect(track.selection == nil && track.caret == 65)
    track.move(by: 9)
    #expect(track.caret == 74 && track.isPlaying)
}

@Test func auditionSpaceRetriggersWhileTheButtonResumes() {
    var track = recording()
    for start in [0, 20] {
        track.seek(to: 50)
        if start != 0 { track.select(from: 70, to: start) }
        track.space()
        #expect(track.isPlaying && track.playhead == start)
        track.advance(frames: 4)
        track.togglePlayback()
        track.advance(frames: 20)
        #expect(!track.isPlaying && track.playhead == start + 4)
        track.togglePlayback()
        track.advance(frames: 3)
        #expect(track.isPlaying && track.playhead == start + 7)
        track.space()
        #expect(track.isPlaying && track.playhead == start)
        track.advance(frames: 8)
        track.space(shift: true)
        #expect(!track.isPlaying && track.playhead == start)
        track.space(shift: true)
        #expect(track.isPlaying && track.playhead == start)
        track.advance(frames: 10)
        track.stop()
        #expect(!track.isPlaying && track.playhead == start)
        #expect(track.playbackRange.lowerBound == start)
    }
}

@Test func auditionVersionsSharePositionSelectionAndPauseState() {
    var track = recording()
    track.play()
    track.advance(frames: 13)
    track.stepVersion(by: 1)
    #expect(track.version == 1 && track.playhead == 13 && track.isPlaying)
    track.select(from: 42, to: 12)
    track.advance(frames: 9)
    track.stepVersion(by: 1)
    #expect(track.version == 2 && track.playhead == 21 && track.isPlaying)
    track.stepVersion(by: .max)
    #expect(track.version == 2)
    track.stepVersion(by: -1)
    #expect(track.version == 1)
    track.pause()
    track.switchVersion(to: -1)
    #expect(track.version == 0 && track.playhead == 21 && !track.isPlaying)
    #expect(track.selection == 12..<42 && track.caret == 12)
    track.switchVersion(to: 99)
    #expect(track.version == 2)
    track.stepVersion(by: .min)
    #expect(track.version == 0)
}

@Test func auditionNaturalEndAndReplacementClearOldPlayback() {
    var track = recording()
    track.seek(to: 97)
    track.play()
    track.advance(frames: 3)
    #expect(!track.isPlaying && track.playhead == 100)
    track.play()
    #expect(track.isPlaying && track.playhead == 0)
    track.advance(frames: .max)
    #expect(!track.isPlaying && track.playhead == 100)
    track.switchVersion(to: 2)
    track.select(from: 5, to: 15)
    track.play()
    let saved = track
    var preview = saved
    preview.select(from: 3, to: 29)
    #expect(preview != saved && track == saved)
    track.pause()
    track.advance(frames: 9)
    #expect(track.playhead == 5)
    track = AuditionTransport(sampleRate: 8_000, frameCount: 1)
    #expect(track.version == 0 && track.sampleRate == 8_000)
    #expect(track.playhead == 0 && track.selection == nil && !track.isPlaying)
    track.select(from: .max, to: .min)
    track.play()
    track.advance(frames: .max)
    #expect(track.isPlaying && track.playhead == 0 && track.selection == 0..<1)
    track.move(by: 1)
    #expect(!track.isPlaying && track.playhead == 1 && track.selection == nil)
}

@Test func auditionClampsBoundsAndHandlesExtremeFrameDeltas() {
    for var empty in [
        AuditionTransport(sampleRate: 44_100, frameCount: .min),
        AuditionTransport(sampleRate: 0, frameCount: 42),
        AuditionTransport(sampleRate: 48_000, frameCount: 20, versionCount: .min, version: .max)
    ] {
        empty.space()
        empty.stepVersion(by: .max)
        #expect(!empty.isPlaying && empty.version == 0)
        #expect(empty.frameCount >= 0 && empty.versionCount >= 0)
    }
    var track = AuditionTransport(sampleRate: 1, frameCount: .max, versionCount: .max, version: .max)
    #expect(track.version == Int.max - 1)
    track.move(by: .max)
    track.move(by: .max)
    #expect(track.playhead == Int.max)
    track.move(by: .min)
    #expect(track.playhead == 0)
    track.select(from: .max, to: Int.max - 5)
    track.play()
    track.advance(frames: 4)
    track.advance(frames: .max)
    #expect(track.playhead == (Int.max - 5) + ((Int.max - 1) % 5))
    let playing = track
    track.advance(frames: .min)
    track.advance(frames: 0)
    track.move(by: 0)
    #expect(track == playing)
}
