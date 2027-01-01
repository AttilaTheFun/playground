import Foundation
import ShakerEditorBuilder
import ShakerWorkspace
import Testing

private func fixture(_ body: (URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("Editor Test \(UUID().uuidString)")
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    for (path, text) in [
        "Package.swift": "fatalError(\"never evaluate the manifest\")",
        "Sources/Paint/Views/Main Editor.swift": "import Ink\nimport SwiftUI",
        "Sources/Ink/Model.swift": "import ShakerEditor",
        "Sources/Paint/Unused.swift": "#embed(\"outside\")",
        "Sources/Paint/Package.swift": "import PackageDescription",
    ] {
        let file = root.appendingPathComponent(path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    try body(root)
}

private let editor = "Sources/Paint/Views/Main Editor.swift"
private let helper = "Sources/Ink/Model.swift"

@Test func onlyNamedToolProvidersAndSelectedHelpersAreStaged() throws {
    try fixture { root in
        _ = try EditorBuild(package: root, module: "Paint", tool: "Palette.Tint", sources: [editor],
                            dependencies: ["Ink=" + helper])
        for name in ["", "_", ".Tint", "Hue.", "Hue..Tint", "Hue._", "Hue()\nimport Ink"] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: "Paint", tool: name, sources: [editor])
            }
        }
        for name in ["Shaker", "ShakerEditor", "shakermedia", "ShakerEditorDescription"] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: "Paint", tool: "Tint", sources: [editor],
                                dependencies: [name + "=" + helper])
            }
        }
        #expect(throws: (any Error).self) {
            try EditorBuild(package: root, module: "Paint", tool: "Tint", sources: ["Sources/Paint/Unused.swift"])
        }
    }
}

@Test func onlySelectedSwiftSourcesAreRead() throws {
    try fixture { root in
        _ = try EditorBuild(package: root, module: "Paint", editor: "Brush", sources: [editor],
                            dependencies: ["Ink=" + helper])
        for name in ["", "_", "X\nimport X", "1Paint", "ShakerEditor", "userapp", "../Ink"] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: name, editor: "Brush", sources: [editor])
            }
        }
        for name in ["", "_", "Brush\nimport Ink", "Paint.Brush", "Brush()"] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: "Paint", editor: name, sources: [editor])
            }
        }
        for input in ["Paint=" + helper, "Ink=" + editor, "Ink", "=File.swift", "Ink=../Model.swift"] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: "Paint", editor: "Brush", sources: [editor],
                                dependencies: [input])
            }
        }
    }
}

@Test func rejectedInputsDoNotGrantSiblingOrExternalAccess() throws {
    try fixture { root in
        let files = FileManager.default
        let alias = root.appendingPathComponent("Sources/Paint/Alias.swift")
        let link = root.appendingPathComponent("Sources/Paint/Other")
        try files.createSymbolicLink(at: alias, withDestinationURL: root.appendingPathComponent(helper))
        try files.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("Sources/Ink"))
        let user = root.appendingPathComponent(editor)
        let paths = ["Package.swift", "Sources/Paint/Package.swift", "Sources/Paint/Unused.swift",
                     "../Model.swift", "Sources/Paint/Alias.swift", "Sources/Paint/Other/Model.swift",
                     "Sources/Paint/../Ink/Model.swift", user.path, "Sources//Ink/Model.swift"]
        for sources in paths.map({ [$0] }) + [[], [editor, editor], Array(repeating: editor, count: 65)] {
            #expect(throws: (any Error).self) {
                try EditorBuild(package: root, module: "Paint", editor: "Brush", sources: sources)
            }
        }
        let grant = try #require(try PackageDirectory(opening: root))
        #expect(try ProjectExport.swiftSource(helper, in: grant, limit: 32) == "import ShakerEditor")
        #expect(throws: ProjectExportError.self) { try ProjectExport.swiftSource(helper, in: grant, limit: 1) }
        #expect(throws: ProjectExportError.self) { try ProjectExport.swiftSource("Package.swift", in: grant, limit: 64) }
        try files.linkItem(at: user, to: root.appendingPathComponent("duplicate.swift"))
        #expect(throws: ProjectExportError.self) { try ProjectExport.swiftSource(editor, in: grant, limit: 512) }
    }
}

@Test func helpersAndSourcesShareTheSameBudget() throws {
    try fixture { root in
        let paths = (0..<15).map { "Sources/Colors/Color\($0).swift" }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources/Colors"),
                                                withIntermediateDirectories: true)
        for path in paths { try Data("import Swift".utf8).write(to: root.appendingPathComponent(path)) }
        func plan(_ helpers: [String]) throws -> EditorBuild {
            try EditorBuild(package: root, module: "Paint", editor: "Brush", sources: [editor], dependencies: helpers)
        }
        let helpers = paths.enumerated().map { "Color\($0.offset)=\($0.element)" }
        _ = try plan(Array(helpers.prefix(14)))
        _ = try plan(paths.map { "Palette=\($0)" })
        #expect(throws: (any Error).self) { try plan(helpers) }
        #expect(throws: (any Error).self) { try plan(["Ink=" + helper, "ink=" + paths[1]]) }
        try Data(repeating: 32, count: 4 * 1024 * 1024).write(to: root.appendingPathComponent(editor))
        #expect(throws: (any Error).self) { try plan(["Ink=" + helper]) }
    }
}

@Test func existingOutputIsNeverReplaced() throws {
    try fixture { root in
        let plan = try EditorBuild(package: root, module: "Paint", editor: "Brush", sources: [editor])
        let target = root.appendingPathComponent("Brush.wasm")
        let original = Data("previous".utf8)
        try original.write(to: target)
        do {
            _ = try plan.build(shaker: root, swiftBin: root, wasmRoot: root, sdkRoot: root,
                               macroPlugin: root, output: target)
            Issue.record("Reused output")
        } catch {
            #expect(error.localizedDescription.contains("unused .wasm"))
        }
        #expect(try Data(contentsOf: target) == original)
    }
}
