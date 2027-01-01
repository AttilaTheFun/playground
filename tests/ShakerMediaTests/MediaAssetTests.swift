import Foundation
@_spi(ShakerAnalysis) import ShakerMedia
import Testing

@Test func isolatedWorkerCanFreezeOrFlattenWithoutAResourceFolder() throws {
    let tone = AudioInput.tone(frequency: 370, duration: 0.04, wave: .sine)
    let original = try tone.render([])
    let sound = try SpectralSound(analyzing: original)
    let live = AudioRecipe(source: tone, effects: [.reconstruct(.balanced)])
    SpectralSound.clearReconstructionCache()
    let frozen = try live.freezing(.synthesized(sound))
    let swift = try MediaDocument.audio(frozen).swiftSource()
    #expect(try MediaDocument(swiftSource: swift) == .audio(frozen))
    #expect(frozen.unfreeze() == live)
    let flat = try frozen.flatten()
    #expect(flat.source == .synthesized(sound) && flat.effects.isEmpty && flat.resourcePaths.isEmpty)
    #expect(throws: MediaFailure.frozen) { try frozen.freezing(.synthesized(sound)) }
    #expect(throws: MediaFailure.invalidSource) { try live.freezing(tone) }
    var progress = [Double]()
    _ = try SpectralSound.reconstructing(original, detail: .balanced) { progress.append($0) }
    #expect(progress.first == 0)
}

@Test func isolatedWorkerPublishesOnlyCheckedRenders() throws {
    let input = ImageInput.gradient(width: 11, height: 2, first: 0, last: 0xFFFFFF)
    let chain = ImageRecipe(source: input, effects: [.trace(TraceSettings()), .invert])
    let bytes = try chain.render().bmp()
    let folder = "Resources/Ink"
    TraceSettings.clearTraceCache()
    for action in [MediaAssetAction.freeze, .flatten] {
        let result = try MediaPublication(action, document: .image(chain), folder: folder, rendered: bytes)
        #expect(result.files.count == 1 && result.files.first?.bytes == bytes)
        let reopened = try MediaDocument(swiftSource: result.document.swiftSource()) { _ in bytes }
        guard case .image(let recipe) = reopened else { Issue.record("Expected drawing"); return }
        #expect(try recipe.render().bmp() == bytes)
        #expect(recipe.isFrozen == (action == .freeze))
        #expect(recipe.effects == (action == .freeze ? chain.effects : []))
    }
    #expect(throws: (any Error).self) {
        try MediaPublication(.freeze, document: .image(chain), folder: folder, rendered: Data([0]))
    }
    #expect(throws: MediaFailure.invalidSource) {
        try MediaPublication(.importSource(bytes), document: .image(chain), folder: folder, rendered: bytes)
    }
}

@Test func proceduralFreezeReferencesOnlyTheSavedRender() throws {
    let path = "Resources/Studio/Render.bmp"
    let input = ImageRecipe(source: .gradient(width: 16, height: 7, first: 255, last: 0xFFFFFF),
                            effects: [.invert, .rotateRight])
    let asset = try MediaAsset(.freeze, document: .image(input), path: path)
    #expect(asset.path == path)
    #expect(asset.bytes == (try input.render().bmp()))
    #expect(asset.document.resourcePath == path)
    #expect(asset.document.resourcePaths == [path])
    let source = try asset.document.swiftSource()
    #expect(source.contains("source: .gradient("))
    #expect(source.contains(#"frozen: .resource("Resources/Studio/Render.bmp")"#))
    #expect(!source.contains("base64"))
    guard case .image(let unopened) = try MediaDocument(swiftSource: source) else {
        Issue.record("Expected an image"); return
    }
    #expect(throws: MediaFailure.missingResource) { try unopened.render() }
    let resolved = try MediaDocument(swiftSource: source, resolving: { _ in asset.bytes })
    guard case .image(let frozen) = resolved else { Issue.record("Expected an image"); return }
    #expect(frozen.isFrozen)
    #expect(frozen.unfreeze() == input)
    #expect(try frozen.render() == input.render())
    #expect(throws: MediaFailure.frozen) { try frozen.replacing(effects: []) }
    #expect(throws: MediaFailure.frozen) { try MediaAsset(.freeze, document: resolved, path: "Resources/Other.bmp") }
    let stale = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: source, resolving: { _ in stale })
    }
}

@Test func savedAudioReadsTwoInputsAndFlattensIntoOneReference() throws {
    let inputPath = "Sources/Music/Resources/Sound.wav"
    let outputPath = "Sources/Music/Resources/Processed.wav"
    let original = try PCMBuffer(sampleRate: 8000, channels: 1, samples: [3, 5, 11, 17]).wav()
    let input = try AudioRecipe(source: .resource(inputPath), effects: [.gain(2), .reverse]).resolving { _ in original }
    let asset = try MediaAsset(.freeze, document: .audio(input), path: outputPath)
    #expect(asset.document.resourcePaths == [inputPath, outputPath])
    let saved = try asset.document.swiftSource()
    var reads = [String]()
    let media = try MediaDocument(swiftSource: saved) { path in
        reads.append(path)
        return path == inputPath ? original : asset.bytes
    }
    #expect(reads == [inputPath, outputPath])
    guard case .audio(let frozen) = media else { Issue.record("Expected audio"); return }
    #expect(frozen.unfreeze() == input)
    #expect(try frozen.render().samples == [34, 22, 10, 6])
    let flat = try MediaAsset(.flatten, document: media, path: "Resources/Flat.wav")
    #expect(flat.document.resourcePaths == ["Resources/Flat.wav"])
    let flattened = try flat.document.swiftSource()
    #expect(!flattened.contains("base64") && !flattened.contains(inputPath) && !flattened.contains(".gain"))
    guard case .audio(let editable) = try MediaDocument(swiftSource: flattened, resolving: { _ in flat.bytes })
    else { Issue.record("Expected audio"); return }
    #expect(editable.effects.isEmpty && !editable.isFrozen)
    #expect(try editable.render() == input.render())
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: saved, resolving: { _ in original })
    }
    #expect(throws: MediaFailure.invalidResource) { try MediaAsset(.flatten, document: media, path: outputPath) }
}

@Test func bothResourcePathsAreValidatedBeforeAnyRead() throws {
    let input = "Resources/input.wav"
    for path in [input, "Resources/../../escape.wav", "Resources/image.bmp", "/tmp/sample.wav"] {
        let recipe = AudioRecipe(source: .resource(input), frozen: .resource(path))
        var count = 0
        #expect(throws: MediaFailure.invalidResource) { try recipe.resolving { _ in count += 1; return Data() } }
        #expect(throws: MediaFailure.invalidResource) { try MediaDocument.audio(recipe).swiftSource() }
        #expect(count == 0)
    }
}

@Test func importingKeepsTheOriginalByteLayoutAndEffectsSeparate() throws {
    let input = try RGBImage(width: 1, height: 2, pixels: [1, 2, 3, 9, 10, 11])
    var bmp = input.bmp()
    bmp[38] = 42 // Non-default horizontal resolution.
    let bytes = try RGBImage.importBMP(bmp) { _ in throw MediaFailure.invalidImage }
    let effects: [ImageEffect] = [.rotateRight, .invert]
    let asset = try MediaAsset(.importSource(bytes), document: .image(ImageRecipe(effects: effects)),
                               path: "Resources/Canvas.bmp")
    #expect(asset.bytes == bmp)
    let source = try asset.document.swiftSource()
    #expect(!source.contains("base64") && source.contains(".rotateRight"))
    guard case .image(let loaded) = try MediaDocument(swiftSource: source, resolving: { _ in asset.bytes })
    else { Issue.record("Expected image"); return }
    #expect(!loaded.isFrozen && loaded.effects == effects)
    #expect(try loaded.replacing(effects: []).render() == input)
    #expect(try loaded.render() == ImageInput.storing(input).render(effects))
    let converted = try RGBImage.importBMP(Data([0x89, 0x50, 0x4E, 0x47])) { bytes in
        #expect(bytes.first == 0x89)
        return input
    }
    #expect(converted == input.bmp())
}

@Test func importValidatesTheNewRecordingBeforeSavingIt() throws {
    var wav = try PCMBuffer(sampleRate: 8000, channels: 1, samples: [20, -50, 10, 30]).wav()
    wav += Data("JUNK".utf8) + Data([2, 0, 0, 0, 41, 42])
    wav[4] = UInt8(wav.count - 8)
    let path = "Resources/Imported.wav"
    let model = AudioRecipe(effects: [.reverse, .gain(2)])
    let asset = try MediaAsset(.importSource(wav), document: .audio(model), path: path)
    #expect(asset.bytes == wav)
    guard case .audio(let sound) = try asset.document.resolving({ _ in asset.bytes })
    else { Issue.record("Expected audio"); return }
    #expect(sound.effects == model.effects && !sound.isFrozen)
    #expect(try sound.render().samples == [60, 20, -100, 40])
    #expect(try sound.replacing(effects: []).render().samples == [20, -50, 10, 30])
    let short = MediaDocument.audio(AudioRecipe(effects: [.trim(start: 0.1, end: 0.2)]))
    #expect(throws: MediaFailure.invalidEffect) { try MediaAsset(.importSource(wav), document: short, path: path) }
    let locked = try sound.freeze()
    #expect(throws: MediaFailure.frozen) {
        try MediaAsset(.importSource(wav), document: .audio(locked), path: "Resources/Next.wav")
    }
    #expect(throws: MediaFailure.invalidImage) {
        try MediaAsset(.importSource(wav), document: .image(ImageRecipe()), path: "Resources/Wrong.bmp")
    }
    #expect(throws: MediaFailure.limit) {
        let excess = Data(repeating: 0, count: MediaDocument.resourceByteLimit + 1)
        _ = try MediaAsset(.importSource(excess), document: .audio(model), path: path)
    }
}

@Test func onlySmallImportsCanBeExplicitlyEmbedded() throws {
    let bmp = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    #expect(try ImageInput.embeddingImport(bmp).render([]).bmp() == bmp)
    let sound = try PCMBuffer(sampleRate: 8000, channels: 1, samples: [1, 2])
    #expect(try AudioInput.embeddingImport(sound.wav()).render([]) == sound)
    let wav = try PCMBuffer(sampleRate: 44100, channels: 1, samples: Array(repeating: 3, count: 44100)).wav()
    #expect(throws: MediaFailure.embeddingLimit) { try AudioInput.embeddingImport(wav) }
    let image = try ImageInput.initial.render([]).bmp()
    #expect(throws: MediaFailure.embeddingLimit) { try ImageInput.embeddingImport(image) }
}
