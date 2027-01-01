import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerWorkspace
import Testing

private let tools = """
import ShakerEditorDescription
let editors = EditorConfiguration(editors: [.source, .image, .audio], tools: [
    .liveTrace,
    .tool("Tint", product: "Paint", type: "Tint", input: "RGBImage", output: "RGBImage"),
    .tool("Gain", product: "Mix", type: "Gain", input: "PCMBuffer", output: "PCMBuffer"),
    .tool("Echo", product: "TextTools", type: "Echo", input: "String", output: "String")
])
"""
private let wasm = Data([0, 97, 115, 109, 1, 0, 0, 0])
private let path = "Resources/Paint/Tint.wasm"

@Test func toolCatalogMatchesExactTypesAndIndexedPaths() throws {
    let catalog = ToolCatalog(configuration: try EditorConfiguration(manifest: tools),
                              resourcePaths: [path, "Resources/mix/Gain.wasm", "Resources/Shaker/LiveTrace.wasm"])
    let images = catalog.matching(input: "RGBImage")
    #expect(images.map(\.id) == ["Shaker.LiveTrace", "Paint.Tint"])
    #expect(images.map(\.artifactPath) == [nil, path])
    #expect(images.map(\.isBuiltIn) == [true, false])
    #expect(images.map(\.isPortable) == [false, true])
    #expect(catalog.matching(input: "PCMBuffer").map(\.artifactPath) == [nil])
    #expect(catalog.matching(input: "Media.RGBImage").isEmpty)
    let standard = ToolCatalog(configuration: .standard).entries
    #expect(Set(standard.map(\.registration)) == [.liveTrace, .reconstructSound])
    let invalid = EditorConfiguration(editors: [.image], tools: [
        .tool("Lookalike", product: "Shaker", type: "LiveTrace", input: "RGBImage", output: "RGBImage"),
        .tool("Parent", product: "../Paint", type: "Tint", input: "RGBImage", output: "RGBImage"),
        .tool("Path", product: "Paint", type: "../Tint", input: "RGBImage", output: "RGBImage"),
    ])
    #expect(ToolCatalog(configuration: invalid, resourcePaths: [path]).entries.isEmpty)
}

@Test func toolPackagesHoldOnlyTheSelectedModuleAndRecheckDeclarations() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let resource = root.appendingPathComponent(path)
    let manifest = root.appendingPathComponent("Editor.swift")
    try files.createDirectory(at: resource.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try Data("fatalError()".utf8).write(to: root.appendingPathComponent("Package.swift"))
    try Data(tools.utf8).write(to: manifest)
    try wasm.write(to: resource)
    let plain = try #require(try SwiftPackageFolder(opening: root))
    #expect(try ToolCatalog(package: plain).entries.allSatisfy { $0.artifactPath == nil })
    let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    let entry = try #require(try ToolCatalog(package: package).entries.first { $0.artifactPath == path })
    let selected = try ToolModule(entry: entry, selected: resource)
    let reviewed = try entry.load(in: package)
    #expect(selected.data == reviewed.data)
    try Data("bad".utf8).write(to: resource)
    #expect(reviewed.data == wasm)
    #expect(throws: ToolModule.Failure.invalid) { try entry.load(in: package) }
    try Data(tools.replacingOccurrences(of: "\"Tint\"", with: "\"Curve\"").utf8).write(to: manifest)
    #expect(throws: ToolModule.Failure.changed) { try entry.load(in: package) }
    try Data("fatalError()".utf8).write(to: manifest)
    #expect(throws: EditorConfiguration.Failure.self) { try entry.load(in: package) }
}

@Test func portableInputGrantsCanonicalizeAndStripContainerMetadata() throws {
    let catalog = ToolCatalog(configuration: try EditorConfiguration(manifest: tools))
    let tint = try #require(catalog.entries.first { $0.id == "Paint.Tint" })
    let gain = try #require(catalog.entries.first { $0.id == "Mix.Gain" })
    let echo = try #require(catalog.entries.first { $0.id == "TextTools.Echo" })
    let image = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    var bmp = image
    bmp[6] = 255 // reserved metadata
    let wav = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: [-10, 0, 10]).wav()
    #expect(try ToolRequest(entry: tint, input: bmp).input == image)
    #expect(try ToolRequest(entry: gain, input: wav).input == wav)
    #expect(throws: MediaFailure.self) { try ToolRequest(entry: gain, input: image) }
    #expect(throws: ToolModule.Failure.refused) { try ToolRequest(entry: echo, input: Data([0xff])) }
    #expect(throws: ToolModule.Failure.unsupported) { try ToolModule(entry: catalog.entries[0], data: wasm) }
}
