import Foundation
import ShakerMedia
import Testing

private let blueRed = ImageInput.gradient(width: 2, height: 1, first: 0x0000FF, last: 0xFF0000)

@Test func imageEffectsComposeInOrderAndRestoreTheOriginal() throws {
    let original = ImageRecipe(source: blueRed)
    let rotated = try original.replacing(effects: [.mirror, .rotateRight])
    let frame = try rotated.render()
    #expect(frame.width == 1 && frame.height == 2)
    #expect(frame.pixels == [255, 0, 0, 0, 0, 255])
    let reversed = try rotated.replacing(effects: [.rotateRight, .mirror])
    #expect(try reversed.render().pixels == [0, 0, 255, 255, 0, 0])
    #expect(try reversed.replacing(effects: []) == original)
    #expect(try RGBImage(bmp: frame.bmp()) == frame)
    let loaded = ImageRecipe(source: .storing(frame), effects: [.invert])
    #expect(try loaded.render().pixels == [0, 255, 255, 255, 255, 0])
}

@Test func frozenImageLocksEditsAndFlatteningMakesAnIndependentInput() throws {
    let model = ImageRecipe(source: blueRed, effects: [.contrast(0.5), .saturation(0), .brightness(0.2)])
    let frozen = try model.freeze()
    #expect(frozen.isFrozen && frozen.source == model.source && frozen.effects == model.effects)
    #expect(throws: MediaFailure.frozen) { try frozen.replacing(effects: []) }
    #expect(throws: MediaFailure.frozen) { try frozen.replacing(source: .initial) }
    #expect(frozen.unfreeze() == model)
    let flat = try frozen.flatten()
    #expect(flat.source.embedded && flat.effects.isEmpty && !flat.isFrozen)
    #expect(try flat.render() == model.render())
    #expect(try model.render().pixels[0] == model.render().pixels[1])
    #expect(model.source == blueRed)
}

@Test func wavRoundTripsStereoAndPreservesFramesDuringEditing() throws {
    let audio = try PCMBuffer(sampleRate: 8_000, channels: 2,
                              samples: [1, -1, 2, -2, 20_000, -20_000, 32_767, -32_768])
    #expect(try PCMBuffer(wav: audio.wav()) == audio)
    #expect(audio.frameCount == 4)
    #expect(audio.peaks(columns: 2).last == 1)
    let source = AudioInput.storing(audio)
    let trim = AudioRecipe(source: source, effects: [.trim(start: 0.25, end: 0.75), .reverse, .gain(2)])
    #expect(try trim.render().samples == [32_767, -32_768, 4, -4])
    let frozen = try trim.freeze()
    #expect(try frozen.render() == trim.render())
    #expect(try frozen.flatten().render() == trim.render())
    #expect(throws: MediaFailure.frozen) { try frozen.replacing(effects: [.reverse]) }
    #expect(try frozen.unfreeze().replacing(effects: []).render() == audio)
}

@Test func toneParametersChangeTheSignalAndFadesRespectSampleRate() throws {
    let a = AudioRecipe(source: .tone(frequency: 320, duration: 0.1, wave: .sine))
    let b = try a.replacing(source: .tone(frequency: 480, duration: 0.1, wave: .triangle))
    #expect(try a.render().frameCount == 4_410)
    #expect(try a.render() != b.render())
    let constant = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [100, 100, 100, 100, 100, 100])
    let fades = AudioRecipe(source: .storing(constant), effects: [.fadeIn(3.0 / 8000), .fadeOut(3.0 / 8000)])
    #expect(try fades.render().samples == [0, 50, 100, 100, 50, 0])
}

@Test func recipesReopenFromLiteralSwiftWithoutExecutingThem() throws {
    let image = ImageRecipe(source: blueRed, effects: [.mirror, .brightness(-0.25), .rotateRight, .invert])
    let tone = AudioRecipe(source: .tone(frequency: 500, duration: 0.02, wave: .square),
                           effects: [.reverse, .gain(0.5), .fadeIn(0.005), .trim(start: 0, end: 0.5)])
    for document in [
        MediaDocument.image(image), .image(try image.freeze()), .image(try image.flatten()),
        .audio(tone), .audio(try tone.freeze()), .audio(try tone.flatten()),
    ] {
        let swift = try document.swiftSource()
        #expect(swift.contains("#Editor("))
        let reopened = try MediaDocument(swiftSource: swift)
        #expect(reopened == document)
        #expect(try reopened.swiftSource() == swift)
        #expect(throws: MediaFailure.invalidSource) { try MediaDocument(swiftSource: swift + "run()") }
    }
    let swift = try MediaDocument.image(image).swiftSource()
    #expect(swift.contains(".brightness(-0.25)"))
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: swift.replacingOccurrences(of: "-0.25", with: "readValue()"))
    }
    let frozen = try MediaDocument.image(image.freeze()).swiftSource()
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: frozen.replacingOccurrences(of: ".invert", with: ".mirror"))
    }
}

@Test func malformedImportsAndInvalidParametersFailBeforeRendering() throws {
    let wav = try AudioRecipe().render().wav()
    #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: wav.dropLast()) }
    var forged = wav
    forged.replaceSubrange(16..<20, with: [255, 255, 255, 255])
    #expect(throws: MediaFailure.invalidAudio) { try PCMBuffer(wav: forged) }
    #expect(throws: MediaFailure.invalidImage) { try RGBImage(bmp: Data(repeating: 0, count: 54)) }
    #expect(throws: MediaFailure.limit) {
        try ImageInput.gradient(width: .max, height: 2, first: 0, last: 1).render([])
    }
    #expect(throws: MediaFailure.invalidEffect) { try blueRed.render([.contrast(.nan)]) }
    #expect(throws: MediaFailure.invalidEffect) {
        try AudioInput.initial.render([.trim(start: 0.5, end: 0.25)])
    }
    #expect(throws: MediaFailure.invalidAudio) {
        try AudioInput.tone(frequency: .infinity, duration: 2, wave: .triangle).render([])
    }
}
