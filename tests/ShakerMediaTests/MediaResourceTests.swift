import Foundation
import ShakerMedia
import Testing

@Test func imageResourceKeepsItsReferenceAcrossFreezeAndRendersFromOneSnapshot() throws {
    let path = "Sources/Viewer/Resources/Tile 1.bmp"
    let bmp = try RGBImage(width: 2, height: 1, pixels: [1, 2, 3, 4, 5, 6]).bmp()
    let original = ImageRecipe(source: .resource(path))
    #expect(throws: MediaFailure.missingResource) { try original.render() }
    let swift = try MediaDocument.image(original).swiftSource()
    #expect(swift.contains(#".resource("Sources/Viewer/Resources/Tile 1.bmp")"#))
    let indexed = try MediaDocument(swiftSource: swift)
    #expect(indexed.resourcePath == path)
    var reads = [String]()
    let loaded = try indexed.resolving { name in
        reads.append(name)
        return bmp
    }
    guard case .image(let recipe) = loaded else { Issue.record("Expected an image"); return }
    let edited = try recipe.replacing(effects: [.mirror, .invert])
    #expect(try edited.render().pixels == [251, 250, 249, 254, 253, 252])
    let frozen = try edited.freeze()
    #expect(frozen.source == original.source)
    #expect(frozen.unfreeze() == edited)
    #expect(try frozen.unfreeze().replacing(effects: []).render().bmp() == bmp)
    #expect(reads == [path])
    let saved = try MediaDocument.image(frozen).swiftSource()
    #expect(saved.contains(#"source: .resource("Sources/Viewer/Resources/Tile 1.bmp")"#))
    #expect(saved.contains("frozen: .rgb"))
    #expect(try MediaDocument(swiftSource: saved, resolving: { _ in bmp }) == .image(frozen))
    let stale = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    #expect(throws: MediaFailure.invalidSource) {
        try MediaDocument(swiftSource: saved, resolving: { _ in stale })
    }
    let flat = try frozen.flatten()
    #expect(flat.resourcePath == nil)
    #expect(flat.effects.isEmpty && flat.source.embedded)
    #expect(try flat.render() == edited.render())
    #expect(try recipe.render().bmp() == bmp)
}

@Test func audioResourceResolvesAtThePackageRootAndFlattensToAnIndependentSignal() throws {
    let wav = try PCMBuffer(sampleRate: 8000, channels: 1, samples: [3, -5, 8, -13]).wav()
    let recipe = AudioRecipe(source: .resource("Resources/Player/Tap.wav"), effects: [.gain(2)])
    let swift = try MediaDocument.audio(recipe).swiftSource()
    let loaded = try recipe.resolving { path in
        #expect(path == "Resources/Player/Tap.wav")
        return wav
    }
    #expect(try loaded.render().samples == [6, -10, 16, -26])
    #expect(try MediaDocument.audio(loaded).swiftSource() == swift)
    let frozen = try loaded.freeze()
    #expect(try frozen.flatten().render().samples == [6, -10, 16, -26])
    #expect(try frozen.unfreeze().replacing(effects: []).render().wav() == wav)
    #expect(throws: MediaFailure.frozen) { try frozen.replacing(effects: []) }
    #expect(throws: MediaFailure.invalidAudio) { try recipe.resolving { _ in Data([0, 1]) } }
    #expect(throws: MediaFailure.limit) {
        try recipe.resolving { _ in Data(repeating: 0, count: MediaDocument.resourceByteLimit + 1) }
    }
    let generated = AudioRecipe()
    #expect(try generated.resolving { _ in throw MediaFailure.missingResource } == generated)
}

@Test func invalidResourceReferencesNeverRequestBytes() throws {
    let paths = [
        "", "./Resources/file.bmp", "/Resources/file.bmp", "file:///tmp/file.bmp",
        "Resources/../private.bmp", "Resources/./file.bmp", "Resources/.private/file.bmp",
        "Resources//file.bmp", "Resources/bad\\folder/file.bmp", "Resources/A.wav",
        "Resources/a%2fb.bmp", "Resources/\".bmp", "Resources/\n.bmp", "Resources/dir. /a.bmp",
        "Resources/" + String(repeating: "z", count: 256) + ".bmp",
        "Sources/Kit/Private/a.bmp", "Sources/../Resources/a.bmp",
    ]
    var reads = 0
    for path in paths {
        let model = ImageRecipe(source: .resource(path))
        #expect(throws: MediaFailure.invalidResource) { try model.resolving { _ in reads += 1; return Data() } }
        #expect(throws: MediaFailure.invalidResource) { try MediaDocument.image(model).swiftSource() }
    }
    let original = try MediaDocument.image(ImageRecipe(source: .resource("Resources/A.bmp"))).swiftSource()
    for invalid in [
        original.replacingOccurrences(of: "Resources/A.bmp", with: "Resources/../A.bmp"),
        original.replacingOccurrences(of: "effects: []", with: "effects: [.contrast(12)]"),
        original + "performAction()",
    ] {
        #expect(throws: MediaFailure.self) {
            try MediaDocument(swiftSource: invalid, resolving: { _ in reads += 1; return Data() })
        }
    }
    #expect(reads == 0)
}
