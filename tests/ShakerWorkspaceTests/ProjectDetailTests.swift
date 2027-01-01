import Foundation
import ShakerEditorDescription
import ShakerWorkspace
import Testing

@Test func productSourceIsAnExplicitChoiceInsideContent() {
    let path = "Sources/Notes/App.swift"
    func detail(_ requested: String?, mode: EditorConfiguration.Navigator = .content,
                selected: String = "Sources/Notes/App.swift", source: Bool = true,
                gallery: Bool = true) -> ProjectDetail {
        let configuration = EditorConfiguration(editors: source ? [.source, .studio] : [.studio])
        return ProjectDetail(configuration: configuration, navigator: mode, offersGallery: gallery,
                             path: selected, requestedSource: requested)
    }
    #expect(detail(nil) == .documents)
    #expect(detail(path) == .productSource)
    #expect(detail(path, selected: "Sources/Shared/Page.swift") == .documents)
    #expect(detail(nil, mode: .files) == .source)
    #expect(detail(nil, gallery: false) == .source)
    #expect(detail(path, source: false) == .documents)
    #expect(detail(path, mode: .files, source: false) == .documents)
    #expect(detail(nil, source: false, gallery: false) == .documents)
    #expect(detail(nil, mode: .files, selected: "Editor.swift", source: false) == .source)
    #expect(detail("Editor.swift", selected: "Editor.swift", source: false) == .documents)
}

@Test func productPickerFollowsTheOldEntryButLeavesAnExplicitHelperOpen() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let viewer = "Sources/Viewer/App.swift"
    let tool = "Sources/Export/main.swift"
    let preview = "Sources/Viewer/Details.swift"
    let model = "Sources/Shared/Page.swift"
    _ = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Notes", products: [
            .executable(name: "Notes", targets: ["Viewer"]),
            .executable(name: "Export", targets: ["Export"]),
            .library(name: "Pages", targets: ["Shared"])
        ], targets: [
            .executableTarget(name: "Viewer", dependencies: ["Shared"]),
            .executableTarget(name: "Export", dependencies: ["Shared"]),
            .target(name: "Shared")
        ])
        """,
        viewer: "import SwiftUI\n@main struct NotesApp: App {}",
        preview: "#Preview { Text(\"Notes\") }",
        model: "struct Page {}",
        tool: "print(42)",
    ], at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try #require(try SwiftPackageFolder(opening: root))
    #expect(folder.followingProductEntry(from: "Notes", to: "Export", selected: viewer) == tool)
    #expect(folder.followingProductEntry(from: "Export", to: "Pages", selected: tool) == model)
    for selected in [preview, model, "Package.swift"] {
        #expect(folder.followingProductEntry(from: "Notes", to: "Export", selected: selected) == nil)
    }
    #expect(folder.followingProductEntry(from: "Notes", to: "Removed", selected: viewer) == nil)
}
