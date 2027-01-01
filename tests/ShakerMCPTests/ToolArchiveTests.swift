import Foundation
import ShakerMCP
import ShakerWorkspace
import Testing

@Test func packingRequiresADeclaredToolAndDoesNotChangeOrdinaryExports() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let client = root.appendingPathComponent("Palette")
    let source = client.appendingPathComponent("Sources/Palette")
    let resources = client.appendingPathComponent("Resources/Paint")
    try manager.createDirectory(at: source, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    try manager.createDirectory(at: resources, withIntermediateDirectories: true)
    let selected = root.appendingPathComponent("Tint.wasm")
    let existing = resources.appendingPathComponent("Tint.wasm")
    let signature = Data([0, 97, 115, 109, 1, 0, 0, 0])
    try signature.write(to: selected)
    let declaration = client.appendingPathComponent("Editor.swift")
    let manifest = """
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(name: "Palette", targets: [.target(name: "Palette")])
    """
    let editor = """
    import ShakerEditorDescription
    let editors = EditorConfiguration(editors: [.image], tools: [
        .tool("Tint", product: "Paint", type: "Tint", input: "RGBImage", output: "RGBImage")
    ])
    """
    try Data(manifest.utf8).write(to: client.appendingPathComponent("Package.swift"))
    try Data(editor.utf8).write(to: declaration)
    await #expect(throws: ToolArchive.Failure.client) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
    try Data("struct Picture {}".utf8).write(to: source.appendingPathComponent("Picture.swift"))
    for id in ["Other.Tint", "Paint.Blur", "Shaker.LiveTrace"] {
        await #expect(throws: ToolArchive.Failure.registration) {
            try await ToolArchive.pack(id: id, package: client, module: selected)
        }
    }
    try Data(editor.replacingOccurrences(of: ".image", with: ".audio").utf8).write(to: declaration)
    await #expect(throws: ToolArchive.Failure.registration) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
    try Data(editor.utf8).write(to: declaration)
    try (signature + Data([1])).write(to: existing)
    await #expect(throws: ToolArchive.Failure.conflictingModule) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
    let folder = try #require(try SwiftPackageFolder(opening: client, includingResources: true))
    let ordinary = try ProjectArchive.files(in: ProjectExport.sourceZIP(folder))
    #expect(ordinary.keys.sorted() == ["Editor.swift", "Package.swift", "Sources/Palette/Picture.swift"])
    try manager.removeItem(at: existing)
    try (signature + Data("/Users/fixture".utf8)).write(to: selected)
    await #expect(throws: ProjectExportError.self) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
    try (signature + Data(repeating: 0, count: 16 * 1024 * 1024)).write(to: selected)
    await #expect(throws: ToolArchive.Failure.size) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
    // An empty Wasm module has the signature but cannot answer inspect.
    try signature.write(to: selected)
    await #expect(throws: (any Error).self) {
        try await ToolArchive.pack(id: "Paint.Tint", package: client, module: selected)
    }
}
