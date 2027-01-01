import Foundation
@_spi(ShakerAnalysis) import ShakerMedia
import Testing

@Suite struct AudioRecipeToolTests {
    private func input(_ frequency: Double = 440) -> AudioInput {
        .tone(frequency: frequency, duration: 0.05, wave: .sine)
    }

    @Test func rejectMismatchedWorkerResult() throws {
        let pcm = try AudioRecipe(source: input(381)).render()
        var fit = try SpectralSound(analyzing: pcm)
        try SpectralSound.rememberAnalysis(fit, for: pcm, detail: .balanced)
        #expect(try SpectralSound.reconstructing(pcm) == fit)
        fit.frames += 1
        #expect(throws: MediaFailure.invalidSpectrum) {
            try SpectralSound.rememberAnalysis(fit, for: pcm, detail: .balanced)
        }
        fit.frames -= 1
        fit.semitones = .infinity
        #expect(throws: MediaFailure.invalidSpectrum) {
            try SpectralSound.rememberAnalysis(fit, for: pcm, detail: .balanced)
        }
    }

    @Test func editAtTheSamePositionAndFlattenOnlyTheChosenPrefix() throws {
        let source = AudioRecipe(source: input(), effects: [.gain(0.8), .reverse])
        let live = try source.reconstructing(.compact, at: 1)
        let after = try live.reconstructing(.detailed, at: 1)
        #expect(after.effects == [.gain(0.8), .reconstruct(.detailed), .reverse])
        let before = try after.beforeEffect(at: 1).render()
        let fit = try SpectralSound.reconstructing(before, detail: .detailed)
        let flat = try after.replacingReconstruction(with: fit, at: 1)
        #expect(flat.effects == [.reverse])
        #expect(flat.source == .synthesized(fit))
        #expect(try after.render() == flat.render())
        #expect(try source.replacingReconstruction(with: fit, at: 0).effects == source.effects)
        #expect(try live.beforeEffect(at: 3) == live)
        #expect(throws: MediaFailure.invalidEffect) { try live.reconstructing(.compact, at: -1) }
        #expect(throws: MediaFailure.invalidEffect) { try live.beforeEffect(at: 4) }
        #expect(throws: MediaFailure.invalidEffect) { try live.replacingReconstruction(with: fit, at: .max) }
    }

    @Test func editingTheInputChangesTheLiveResultAndCacheEvictionIsSafe() throws {
        let model = try AudioRecipe(source: input()).reconstructing(.compact, at: 0)
        let first = try model.render()
        let other = try model.replacing(source: input(880))
        #expect(try other.render() != first)
        SpectralSound.clearReconstructionCache()
        #expect(try model.render() == first)
        let swift = try MediaDocument.audio(model).swiftSource()
        #expect(swift.contains(".reconstruct(.compact)"))
        #expect(!swift.contains("synthesized"))
        #expect(try MediaDocument(swiftSource: swift) == .audio(model))
        #expect(throws: MediaFailure.invalidSource) {
            try MediaDocument(swiftSource: swift.replacingOccurrences(of: ".compact", with: "load()"))
        }
    }

    @Test func frozenSoundKeepsItsLinkUntilFlattenedIntoEditableSwift() throws {
        let path = "Resources/Music/Take.wav"
        let wav = try input().render([]).wav()
        let linked = AudioRecipe(source: .resource(path), effects: [.reconstruct(.compact)])
        let live = try linked.resolving { _ in wav }
        #expect(live.keepsModel)
        let frozen = try live.freeze()
        #expect(frozen.unfreeze() == live)
        #expect(throws: MediaFailure.frozen) { try frozen.reconstructing(.detailed, at: 0) }
        let swift = try MediaDocument.audio(frozen).swiftSource()
        #expect(swift.contains(path) && swift.contains("synthesized"))
        let read = try MediaDocument(swiftSource: swift, resolving: { _ in wav })
        #expect(read == .audio(frozen))
        let flat = try frozen.flatten()
        let result = try MediaDocument.audio(flat).swiftSource()
        #expect(flat.effects.isEmpty && flat.resourcePaths.isEmpty && !flat.isFrozen)
        #expect(result.contains(".synthesized") && !result.contains("base64") && !result.contains(path))
        #expect(try flat.render() == live.render())
        #expect(try live.selfContained().render() == flat.render())
        #expect(throws: MediaFailure.missingResource) { try linked.selfContained() }
        let replacement = try input(220).render([]).wav()
        let changed = try MediaDocument(swiftSource: swift, resolving: { _ in replacement })
        guard case .audio(let saved) = changed else { Issue.record("Expected audio"); return }
        #expect(try saved.render() == frozen.render())
        #expect(try saved.unfreeze().render() == linked.resolving { _ in replacement }.render())
        #expect(try saved.unfreeze().render() != saved.render())
    }

    @Test func frozenInstrumentOpensAsWrittenWithoutAnalyzingItsInput() throws {
        let live = AudioRecipe(source: input(373), effects: [.reconstruct(.detailed)])
        let pcm = try live.renderInput()
        let frozen = try live.freeze()
        guard case .synthesized(var sound) = frozen.frozen else { Issue.record("Expected synth"); return }
        sound.semitones = 7
        let source = try MediaDocument.audio(frozen).swiftSource()
        let edited = source.replacingOccurrences(of: "semitones: 0.0,", with: "semitones: 7.0,")
        #expect(edited != source)
        SpectralSound.clearReconstructionCache()
        let first = try MediaDocument(swiftSource: edited)
        let again = try MediaDocument(swiftSource: first.swiftSource())
        guard case .audio(let saved) = again else { Issue.record("Expected audio"); return }
        #expect(saved.frozen == .synthesized(sound))
        #expect(try saved.render() == sound.render())
        #expect(try saved.render() != frozen.render())
        #expect(saved.unfreeze() == live)
        // A cache hit emits only the final 1. A fresh analysis starts at 0.
        var events = [Double]()
        _ = try SpectralSound.reconstructing(pcm, detail: .detailed) { events.append($0) }
        #expect(events.first == 0)
        #expect(try saved.unfreeze().render() == frozen.render())
    }

    @Test func reconstructionThenGainKeepsItsOwnValidatedSamples() throws {
        let effects: [AudioEffect] = [.reconstruct(.compact), .gain(0.5)]
        let other = try input(747).render([])
        let recipe = AudioRecipe(source: input(), effects: effects, frozen: .storing(other))
        let code = try MediaDocument.audio(recipe).swiftSource()
        #expect(try MediaDocument(swiftSource: code) == .audio(recipe))
        #expect(try recipe.render() == other)
        let bad = AudioRecipe(source: input(), effects: effects, frozen: .wav(base64: "AAAA"))
        #expect(throws: (any Error).self) { try MediaDocument.audio(bad).swiftSource() }
    }

    @Test func cancellationWinsEvenIfTheAnswerIsAlreadyCached() async throws {
        let buffer = try input().render([])
        _ = try SpectralSound.reconstructing(buffer)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpectralSound.reconstructing(buffer)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
