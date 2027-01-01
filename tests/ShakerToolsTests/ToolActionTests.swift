import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerTools
import Testing

@Test func changeTracePreservesConfigurationAndDownstreamEdits() throws {
    let image = ImageInput.gradient(width: 32, height: 16, first: 0x0, last: 0xffffff)
    let document = MediaDocument.image(.init(source: image, effects: [.mirror]))
    let started = try ToolActions.editing(document, mode: .live, tool: .liveTrace, settings: ["colors": "3"], index: 0)
    let edited = try ToolActions.editing(started, mode: .live, tool: .liveTrace, settings: ["smoothing": "0.2"], index: 0)
    guard case .image(let recipe) = edited else { Issue.record("No image"); return }
    #expect(recipe.effects == [.trace(.init(smoothing: 0.2, colors: 3)), .mirror])
    let locked = try ToolActions.editing(edited, mode: .freeze)
    #expect(throws: MediaFailure.frozen) {
        try ToolActions.editing(locked, mode: .live, tool: .liveTrace, index: 0)
    }
    let reopened = try MediaDocument(swiftSource: locked.swiftSource())
    #expect(try ToolActions.editing(reopened, mode: .unfreeze).swiftSource() == edited.swiftSource())
    #expect(throws: MediaFailure.invalidEffect) {
        try ToolActions.editing(edited, mode: .live, tool: .reconstructSound)
    }
    #expect(throws: ToolSetting.Failure.self) {
        try ToolActions.editing(edited, mode: .live, tool: .liveTrace, settings: ["colors": "0"])
    }
}

@Test func tracedAssetIsStandaloneAndRescalable() async throws {
    let image = ImageInput.gradient(width: 12, height: 9, first: 0x0, last: 0xffffff)
    let bytes = try image.render([]).bmp()
    let output = try await ToolActions.run(.liveTrace, input: bytes, settings: ["colors": "2"], format: "swift")
    let text = String(decoding: output.bytes, as: UTF8.self)
    guard case .image(let parsed) = try MediaDocument(swiftSource: text) else {
        Issue.record("Expected #Editor image")
        return
    }
    let vector = try #require(try parsed.vectorImage())
    #expect(parsed.resourcePaths.isEmpty && parsed.effects.isEmpty)
    #expect(Set(vector.paths.map(\.fill)).count == 2)
    let svg = try await ToolActions.run(.liveTrace, input: bytes, settings: ["colors": "2"], format: "svg")
    #expect(try String(decoding: svg.bytes, as: UTF8.self) == vector.svg())
}

@Test func soundToolAndRecipeHaveIdenticalEditableOutput() async throws {
    let input = AudioInput.tone(frequency: 330, duration: 0.16, wave: .square)
    let bytes = try input.render([]).wav()
    let requested = ["level": "2"]
    let processed = try await ToolActions.run(.reconstructSound, input: bytes, settings: requested, format: "swift")
    let song = try ToolActions.editing(.audio(.init(source: input)), mode: .flatten,
                                       tool: .reconstructSound, settings: requested)
    #expect(try processed.bytes == Data(song.swiftSource().utf8))
    #expect(processed.match?.exact == true)
    #expect(song.resourcePaths.isEmpty)
    await #expect(throws: ToolSetting.Failure.self) {
        try await ToolActions.run(.reconstructSound, input: bytes, settings: ["level": "2.3"], format: "wav")
    }
}
