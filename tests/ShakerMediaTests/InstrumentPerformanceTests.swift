import Foundation
import ShakerMedia
import Testing

@Test func recordingDistinguishesAnInstantTapFromAHeldNoteOfTheSamePitch() {
    var keys = InstrumentPerformance()
    keys.record()
    keys.press("a", at: 12)
    keys.release("a", at: 12)
    keys.press("a", at: 13)
    #expect(keys.take.map(\.duration) == [0, 0])
    #expect(keys.openNotes == [1])
    keys.press(pointer: 9, pitch: 60, at: 13.1)
    keys.release("a", at: 13.2)
    #expect(keys.openNotes == [1])
    keys.panic(at: 14)
    #expect(keys.openNotes.isEmpty)
    #expect(keys.take.map(\.duration) == [0, 1])
}

@Test func instrumentPhysicalKeysAndLabelsCoverAChromaticallyOrderedKeyboard() {
    let codes = ["KeyA", "KeyW", "KeyS", "KeyE", "KeyD", "KeyF", "KeyT", "KeyG", "KeyY",
                 "KeyH", "KeyU", "KeyJ", "KeyK", "KeyO", "KeyL", "KeyP", "Semicolon", "Quote"]
    for (code, label) in zip(codes, "awsedftgyhujkolp;'") {
        #expect(InstrumentPerformance.pitch(for: code, octave: 4) == InstrumentPerformance.pitch(for: String(label), octave: 4))
    }
    #expect(codes.compactMap { InstrumentPerformance.pitch(for: $0, octave: 4) } == Array(60...77))
    #expect(InstrumentPerformance.pitch(for: "KeyA", octave: .min) == nil)
    #expect(InstrumentPerformance.pitch(for: "KeyA", octave: .max) == nil)
    #expect(InstrumentPerformance.pitch(for: "KeyQ", octave: 4) == nil)
    #expect(InstrumentPerformance.pitch(for: "KeyA", octave: 0) == InstrumentPerformance.pitches.lowerBound)
    #expect(InstrumentPerformance.pitch(for: "Quote", octave: 8) == InstrumentPerformance.pitches.upperBound)
}

@Test func instrumentOctaveChangesNeverMoveHeldKeys() {
    var performance = InstrumentPerformance()
    #expect(performance.octave == 4)
    #expect(performance.press("KeyF", at: 0) == 65)
    #expect(performance.press("Digit5", at: 1) == nil)
    #expect(performance.press("f", at: 1) == nil)
    #expect(performance.press("KeyG", at: 1) == 79)
    #expect(performance.held == [65, 79])
    #expect(performance.release("F", at: 2) == 65)
    #expect(performance.release("KeyF", at: 2) == nil)
    performance.setOctave(.min)
    #expect(performance.octave == 0)
    performance.setOctave(.max)
    #expect(performance.octave == 8)
    performance.press("4", at: 3)
    #expect(performance.release("G", at: 3) == 79)
    #expect(performance.press("G", at: 3) == 67)
}

@Test func instrumentTouchAndKeyboardShareOneVoiceUntilLastRelease() {
    var performance = InstrumentPerformance()
    performance.record()
    #expect(performance.press(pointer: 4, pitch: 60, at: 13) == 60)
    #expect(performance.press(pointer: 4, pitch: 61, at: 14) == nil)
    #expect(performance.press(pointer: 5, pitch: 60, at: 15) == nil)
    #expect(performance.press("A", at: 16) == nil)
    #expect(performance.held == [60])
    #expect(performance.release(pointer: 4, at: 17) == nil)
    #expect(performance.release("KeyA", at: 18) == nil)
    #expect(performance.release(pointer: 5, at: 19) == 60)
    #expect(performance.held.isEmpty)
    #expect(performance.take.map(\.duration) == [6])
}

@Test func instrumentRecordsSimultaneousAttacksAndOverlappingDurations() throws {
    var performance = InstrumentPerformance()
    performance.record()
    #expect(performance.elapsed(at: 500) == 0)
    performance.press("G", at: 512)
    performance.press("A", at: 512)
    performance.press(pointer: 17, pitch: 71, at: 512.25)
    performance.release("A", at: 512.5)
    performance.press("A", at: 512.625)
    performance.release("G", at: 512.75)
    performance.finish(at: 513)
    #expect(!performance.isRecording)
    #expect(performance.held == [60, 71])
    #expect(performance.take.map(\.pitch) == [67, 60, 71, 60])
    #expect(performance.take.map(\.start) == [0, 0, 0.25, 0.625])
    #expect(performance.take.map(\.duration) == [0.75, 0.5, 0.75, 0.375])
    let bytes = try JSONEncoder().encode(performance.take)
    performance.panic(at: 514)
    #expect(performance.held.isEmpty)
    #expect(try JSONDecoder().decode([InstrumentPerformance.Note].self, from: bytes) == performance.take)
}

@Test func instrumentArmsNondestructivelyAndFinishesOnBlur() {
    var performance = InstrumentPerformance()
    performance.record()
    performance.press("F", at: 10)
    performance.press(pointer: 1, pitch: 90, at: 10.25)
    performance.panic(at: 10.5)
    #expect(performance.held.isEmpty)
    #expect(!performance.isRecording)
    #expect(performance.take.map(\.duration) == [0.5, 0.25])
    let previous = performance.take
    performance.press("F", at: 12)
    performance.record()
    performance.press("F", at: 13)
    performance.press("Digit4", at: 14)
    performance.press(pointer: 1, pitch: .min, at: 15)
    performance.press("A", at: .nan)
    performance.finish(at: 16)
    #expect(performance.take == previous)
    performance.record()
    performance.press("W", at: 20)
    #expect(performance.take.map(\.pitch) == [61])
    performance.clearTake()
    #expect(performance.take.isEmpty)
    #expect(!performance.isRecording)
    #expect(performance.held == [65, 61])
}

@Test func instrumentClockFinishesAnUnreleasedChordWithoutAnotherEvent() throws {
    var performance = InstrumentPerformance()
    performance.record()
    #expect(performance.advanceRecording(to: 90) == 0)
    #expect(performance.isRecording)
    performance.press("A", at: 101)
    performance.press(pointer: 1, pitch: 65, at: 103)
    performance.release("A", at: 104)
    #expect(performance.advanceRecording(to: 160.75) == 59.75)
    #expect(performance.advanceRecording(to: 140) == 59.75)
    #expect(performance.isRecording)
    #expect(performance.advanceRecording(to: 161.2) == 60)
    #expect(performance.reachedLimit == .duration)
    #expect(!performance.isRecording)
    #expect(performance.openNotes.isEmpty)
    #expect(performance.held == [65])
    #expect(performance.take.map(\.duration) == [3, 58])
    let swift = try performance.swiftSource()
    performance.panic(at: 163)
    #expect(performance.held.isEmpty)
    #expect(try performance.swiftSource() == swift)
    #expect(performance.reachedLimit == .duration)
    performance.record()
    #expect(performance.reachedLimit == nil)
    performance.panic(at: 190)
    #expect(performance.reachedLimit == nil)
    #expect(try performance.swiftSource() == swift)
}

@Test func instrumentRecordingCapsTimeWithoutStoppingThePlayer() {
    var performance = InstrumentPerformance()
    performance.record()
    performance.press("A", at: 100)
    performance.press("W", at: 159.5)
    #expect(performance.elapsed(at: 161) == 60)
    #expect(performance.press("D", at: 161) == 64)
    #expect(!performance.isRecording)
    #expect(performance.take.map(\.duration) == [60, 0.5])
    #expect(performance.held == [60, 61, 64])
}

@Test func instrumentRecordingCapsEventCountWithoutTruncatingTheFinalRelease() {
    var performance = InstrumentPerformance()
    performance.record()
    for i in 0..<InstrumentPerformance.noteLimit {
        let time = Double(i) / 32
        performance.press("A", at: time)
        performance.release("A", at: time + 1.0 / 64)
    }
    #expect(!performance.isRecording)
    #expect(performance.take.count == InstrumentPerformance.noteLimit)
    #expect(performance.take.last?.duration == 1.0 / 64)
    #expect(performance.reachedLimit == .noteCount)
    #expect(performance.press("A", at: 20) == 60)
    #expect(performance.take.count == InstrumentPerformance.noteLimit)
}

@Test func instrumentSwiftExportKeepsChordOverlapsAndAlignedEndpoints() throws {
    var performance = InstrumentPerformance()
    performance.record()
    performance.press("F", at: 3)
    performance.press("G", at: 3)
    performance.press(pointer: 1, pitch: 60, at: 3.1234564)
    performance.release("F", at: 3.1234564)
    performance.finish(at: 3.1234568)
    let expected = """
    import ShakerMedia

    let take: [InstrumentPerformance.Note] = [
        .init(pitch: 65, start: 0.0, duration: 0.123456),
        .init(pitch: 67, start: 0.0, duration: 0.123457),
        .init(pitch: 60, start: 0.123456, duration: 0.000001),
    ]

    """
    let recorded = performance.take
    #expect(try performance.swiftSource() == expected)
    #expect(performance.take == recorded)
    #expect(recorded.first == InstrumentPerformance.Note(pitch: 65, start: 0, duration: 3.1234564 - 3))
}

@Test func instrumentSwiftExportRefusesEmptyAndUnfinishedTakesWithoutMutation() throws {
    var performance = InstrumentPerformance()
    #expect(throws: InstrumentPerformance.ExportFailure.empty) { try performance.swiftSource() }
    performance.record()
    performance.press("A", at: 9)
    #expect(throws: InstrumentPerformance.ExportFailure.recording) { try performance.swiftSource() }
    #expect(performance.held == [60])
    performance.finish(at: 10)
    let previous = try performance.swiftSource()
    performance.record()
    #expect(throws: InstrumentPerformance.ExportFailure.recording) { try performance.swiftSource() }
    performance.finish(at: 12)
    #expect(try performance.swiftSource() == previous)
}
