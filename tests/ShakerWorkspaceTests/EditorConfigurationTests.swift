import Foundation
import ShakerEditorDescription
import ShakerWorkspace
import Testing

@Test func newMediaRequiresAnEnabledBuiltInImageOrAudioEditor() throws {
    let workshop = try ProjectTemplate.workshop.files(named: "Bench")
    let manifest = try #require(workshop["Editor.swift"])
    let config = try EditorConfiguration(manifest: String(decoding: manifest, as: UTF8.self))
    #expect(!config.allowsNewMedia)
    #expect(EditorConfiguration.standard.allowsNewMedia)
    #expect(EditorConfiguration(editors: [.image]).allowsNewMedia)
    #expect(EditorConfiguration(editors: [.audio]).allowsNewMedia)
    let guest = EditorRegistration.editor("Image", product: "Graphics", type: "Canvas", accepts: .type("Art"))
    #expect(!EditorConfiguration(editors: [.source, guest]).allowsNewMedia)
}

@Test func configurationsDiscoverEditorsByTypeAndProtocol() throws {
    let manifest = """
    import ShakerEditorDescription
    // This is intentionally a music-only project.
    let editors = EditorConfiguration(
        editors: [
            .editor("Note Roll", product: "MIDI", type: "Timeline", accepts: .type("Song")),
            .audio,
            .editor("Meters", product: "Meters", type: "Levels", accepts: .conforming(to: "Audio"), symbol: "chart.bar")
        ],
        navigator: .content
    )
    """
    let config = try EditorConfiguration(manifest: manifest)
    #expect(config.navigator == .content)
    #expect(!config.allowsSource)
    #expect(config.matching(type: "Song", conformances: ["Audio"]).map(\.name) == ["Note Roll", "Audio", "Meters"])
    #expect(config.matching(type: "Rhythm", conformances: ["Audio"]).map(\.name) == ["Audio", "Meters"])
    #expect(config.matching(type: "Image").isEmpty)
    #expect(try EditorConfiguration(manifest: ProjectTemplate.editor) == .standard)
}

@Test func editorManifestRejectsDynamicNamesAndTrailingStatements() throws {
    for invalid in [
        ".source, .source", "program()", "", ".unknown", ".image], navigator: .content); reset(); //",
        #".editor("Test", product: "../Bad", type: "Code", accepts: .type("Model"))"#,
        #".editor("Test", product: "Editor", type: "Code\(read())", accepts: .type("Model"))"#,
    ] {
        let manifest = """
        import ShakerEditorDescription
        let editors = EditorConfiguration(editors: [\(invalid)])
        """
        #expect(throws: EditorConfiguration.Failure.self) { try EditorConfiguration(manifest: manifest) }
    }
    #expect(throws: EditorConfiguration.Failure.invalid) {
        try EditorConfiguration(manifest: ProjectTemplate.editor + "\nrun()")
    }
    #expect(throws: EditorConfiguration.Failure.oversized) {
        try EditorConfiguration(manifest: String(repeating: " ", count: 65_537))
    }
}
