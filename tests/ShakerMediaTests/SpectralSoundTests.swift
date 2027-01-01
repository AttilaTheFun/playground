import Foundation
import ShakerMedia
import Testing

@Test func libraryExportContainsOnlyTheReusableSynthAndItsEffects() throws {
    let sound = SpectralSound(sampleRate: 44_100, frames: 999, semitones: -2.5, noiseGain: 0.75,
                              partials: [.init(frequency: 392.3, gain: 0.3)],
                              noise: [.init(low: 800, high: 8_000, gain: 0.05)])
    let recipe = AudioRecipe(source: .synthesized(sound), effects: [.reverse, .gain(0.45)])
    let source = try recipe.swiftFactory(named: "Latch2")
    #expect(source.hasPrefix("import ShakerMedia\n\npublic func makeLatch2("))
    #expect(source.contains("semitones: Double = -2.5"))
    #expect(source.contains("noiseGain: Double = 0.75"))
    #expect(source.contains("semitones: semitones, noiseGain: noiseGain"))
    #expect(source.contains(".reverse,\n            .gain(0.45),"))
    #expect(!source.contains("Editor") && !source.contains("base64"))
    #expect(throws: MediaFailure.frozen) { try recipe.freeze().swiftFactory(named: "Frozen") }
    #expect(throws: MediaFailure.invalidSpectrum) { try AudioRecipe().swiftFactory(named: "Tone") }
    for name in ["", "1", "a", "Upper Case", "/tmp/Name", "Name()\n", "A.swift", String(repeating: "A", count: 65)] {
        #expect(throws: MediaFailure.invalidSoundName) { try recipe.swiftFactory(named: name) }
    }
}

@Test func synthesizedSourcesRoundTripWithEffectsWithoutAnyFile() throws {
    let sound = SpectralSound(sampleRate: 16_000, frames: 8_000, channels: 2, semitones: -1, noiseGain: 0.6, partials: [
        .init(frequency: 400, gain: 0.35, phase: 0.8, envelope: [.init(0, 0), .init(0.01, 1), .init(0.5, 0)]),
        .init(frequency: 600, gain: 0.25, channel: 1, pitch: [.init(0, 1), .init(0.4, 0.6)]),
    ], noise: [
        .init(low: 1_000, high: 5_000, gain: 0.02, envelope: [.init(0.1, 1), .init(0.15, 0)]),
    ])
    let input = AudioRecipe(source: .synthesized(sound), effects: [.gain(0.6), .trim(start: 0.1, end: 0.5)])
    let code = try MediaDocument.audio(input).swiftSource()
    #expect(code.contains("frequency: 400.0"))
    #expect(code.contains("envelope: SpectralSound.curve([0.0: 0.0, 0.01: 1.0, 0.5: 0.0])"))
    #expect(code.contains("pitch: SpectralSound.curve([0.0: 1.0, 0.4: 0.6])"))
    #expect(!code.contains("base64"))
    #expect(!code.contains(".resource("))
    let loaded = try MediaDocument(swiftSource: code) { _ in throw MediaFailure.missingResource }
    #expect(loaded == .audio(input))
    #expect(try loaded.swiftSource() == code)
    let spelledOut = code.replacingOccurrences(of: "SpectralSound.curve([0.0: 1.0, 0.4: 0.6])",
                                                with: "[.init(0.0, 1.0), .init(0.4, 0.6)]")
    #expect(try MediaDocument(swiftSource: spelledOut) == loaded)
    for replacement in ["0.0: 0.6", "-0.4: 1.0", "0.4: value()", "0.4, 0.6", "0.4: 0.6, 0.2: 0.1"] {
        #expect(throws: (any Error).self) {
            try MediaDocument(swiftSource: code.replacingOccurrences(of: "0.4: 0.6", with: replacement))
        }
    }
    let buffer = try input.render()
    #expect(buffer.frameCount == 3_200 && buffer.channels == 2)
    #expect(try input.render() == buffer)
    let frozen = try input.freeze()
    #expect(try MediaDocument(swiftSource: MediaDocument.audio(frozen).swiftSource()) == .audio(frozen))
    #expect(frozen.unfreeze() == input)
    #expect(try input.flatten().render() == buffer)
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: code.replacingOccurrences(of: "400.0", with: "read()"))
    }
    #expect(throws: MediaFailure.invalidSpectrum) {
        try MediaDocument(swiftSource: code.replacingOccurrences(of: "400.0", with: "1e999"))
    }
}

@Test func oscillatorPhaseEnvelopeAndPitchEditsAreAudible() throws {
    let curve = SpectralSound.curve([0.2: 1, 0.05: 0.3])
    #expect(curve == [.init(0.2, 1), .init(0.05, 0.3)])
    var sound = SpectralSound(sampleRate: 8_000, frames: 2_000, partials: [
        .init(frequency: 500, gain: 0.5, envelope: [.init(0.01, 0), .init(0.02, 1), .init(0.03, 0)]),
    ])
    let pcm = try sound.render()
    #expect(pcm.samples.prefix(81).allSatisfy { $0 == 0 })
    #expect(pcm.samples.suffix(from: 240).allSatisfy { $0 == 0 })
    #expect(abs(Int(pcm.samples[164]) - 15_565) < 2)
    sound.semitones = 12
    let raised = try sound.render()
    #expect(raised.frameCount == pcm.frameCount)
    #expect(abs(raised.samples[164]) <= 1)
    #expect(raised.samples[162] > 15_000)
    sound.partials[0].frequency = 3_000
    #expect(try sound.render().samples.allSatisfy { $0 == 0 })
}

@Test func syntheticNoiseHasARepeatableSeedAndASeparateGain() throws {
    var sound = SpectralSound(sampleRate: 8_000, frames: 4_000, partials: [], noise: [
        .init(low: 100, high: 1_500, gain: 0.1),
    ])
    let pcm = try sound.render()
    #expect(try sound.render() == pcm)
    #expect(pcm.samples.contains { $0 > 1_000 })
    sound.noiseGain = 0
    #expect(try sound.render().samples.allSatisfy { $0 == 0 })
}

@Test func aBadSoundIsRejectedBeforeAllocatingOrRendering() throws {
    var valid = SpectralSound(sampleRate: 8_000, frames: 1_024, partials: [.init(frequency: 400, gain: 0.2)])
    for bad in [Double.infinity, .nan, -.infinity, 4_001, -200] {
        var sound = valid
        sound.partials[0].frequency = bad
        #expect(throws: MediaFailure.invalidSpectrum) { try sound.render() }
    }
    for end in [Double.nan, 0, 0.0000001, -0.1, 0.2] {
        var sound = valid
        sound.partials[0].envelope = [.init(0, 0), .init(end, 1)]
        #expect(throws: MediaFailure.invalidSpectrum) { try sound.render() }
    }
    valid.frames = Int.max
    #expect(throws: MediaFailure.invalidSpectrum) { try valid.render() }
    valid.frames = 1_200_000
    var mono = valid
    mono.noiseCorrelation = 0.1
    #expect(throws: MediaFailure.invalidSpectrum) { try mono.validate() }
    var stereo = valid
    stereo.frames = 4_096
    stereo.channels = 2
    for value in [Double.nan, -1.001, 1.001] {
        stereo.noiseCorrelation = value
        #expect(throws: MediaFailure.invalidSpectrum) { try stereo.validate() }
    }
    valid.partials = Array(repeating: valid.partials[0], count: 60)
    #expect(throws: MediaFailure.limit) { try valid.render() }
    valid.frames = 2
    #expect(throws: MediaFailure.invalidEffect) {
        try AudioInput.synthesized(valid).validateRecipe([.trim(start: 0, end: 0.1)])
    }
}
