import ShakerEditorDescription
import Testing

private func configuration(_ tools: String) throws -> EditorConfiguration {
    try EditorConfiguration(manifest: """
        import ShakerEditorDescription
        let editors = EditorConfiguration(
            editors: [.source, .image, .audio],
            tools: [\(tools)],
            navigator: .content
        )
        """)
}

@Test func defaultToolsFollowEnabledEditorsAndAnEmptyListDisablesThem() throws {
    #expect(EditorConfiguration.standard.tools == [.liveTrace, .reconstructSound])
    #expect(EditorConfiguration(editors: [.source]).tools.isEmpty)
    let album = try EditorConfiguration(manifest: """
        import ShakerEditorDescription
        let editors = EditorConfiguration(editors: [.audio], navigator: .content)
        """)
    #expect(album.tools == [.reconstructSound])
    #expect(try configuration("").tools.isEmpty)
}

@Test func discoverTransformationsInManifestOrderAndComposeByOutputType() throws {
    let hue = ToolRegistration.tool("Hue", product: "Paint", type: "Hue",
                                     input: "RGBImage", output: "RGBImage", symbol: "circle")
    let resize = ToolRegistration.tool("Resize", product: "Drawing", type: "Effects.Resize",
                                        input: "VectorImage", output: "Geometry.Path")
    let album = try configuration("""
        .tool("Hue", product: "Paint", type: "Hue", input: "RGBImage", output: "RGBImage", symbol: "circle"),
        .liveTrace,
        .reconstructSound,
        .tool("Resize", product: "Drawing", type: "Effects.Resize", input: "VectorImage", output: "Geometry.Path"),
    """)
    #expect(album.tools == [hue, .liveTrace, .reconstructSound, resize])
    #expect(album.navigator == .content)
    #expect(album.matchingTools(input: hue.output) == [hue, .liveTrace])
    #expect(album.matchingTools(input: ToolRegistration.liveTrace.output) == [resize])
    #expect(album.matchingTools(input: "PCMBuffer") == [.reconstructSound])
    #expect(album.matchingTools(input: "Image").isEmpty)
    #expect(album.tools.map(\.id) == ["Paint.Hue", "Shaker.LiveTrace", "Shaker.ReconstructSound", "Drawing.Effects.Resize"])
}

@Test func toolDeclarationsRejectDuplicatesNonliteralCodeAndInvalidNames() throws {
    let thirdParty = #".tool("Mask", product: "Paint", type: "Mask", input: "RGBImage", output: "RGBImage")"#
    for invalid in [
        "toolFactory()", ".unknown", ".image", ".liveTrace, .liveTrace", thirdParty + ", " + thirdParty,
        #".tool("Trace", product: "Shaker", type: "LiveTrace", input: "Image", output: "Vector")"#,
        #".tool("Go", product: "../Path", type: "Type", input: "I", output: "O")"#,
        #".tool("Go", product: "Test", type: "A..B", input: "I", output: "O")"#,
        #".tool("Go", product: "Test", type: "A", input: "\(read())", output: "O")"#,
        #".tool("Go", product: "Test", type: "A", input: "I", output: doWork())"#,
        ".reconstructSound]); run(); //"
    ] {
        #expect(throws: EditorConfiguration.Failure.self) { try configuration(invalid) }
    }
    let many = (0..<62).map {
        ".tool(\"T\", product: \"P\", type: \"T\($0)\", input: \"I\", output: \"O\")"
    }.joined(separator: ",")
    #expect(throws: EditorConfiguration.Failure.oversized) { try configuration(many) }
}
