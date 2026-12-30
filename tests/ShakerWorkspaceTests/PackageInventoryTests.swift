import Foundation
import ShakerWorkspace
import Testing

private func inventoryFixture(_ body: (URL) throws -> Void) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let package = root.appendingPathComponent("Books")
    try files.createDirectory(at: package, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let manifest = """
    import PackageDescription
    let package = Package(name: "Books", products: [.executable(name: "Reader", targets: ["App"])],
        targets: [.executableTarget(name: "App", path: ".")])
    """
    try Data(manifest.utf8).write(to: package.appendingPathComponent("Package.swift"))
    try Data("let title = 1".utf8).write(to: package.appendingPathComponent("Main.swift"))
    try body(package.resolvingSymlinksInPath())
}

@Test func revealingAResourceRechecksItsPathAndRejectsLinks() throws {
    try inventoryFixture { root in
        let files = FileManager.default
        let assets = root.appendingPathComponent("Art")
        let icon = assets.appendingPathComponent("Icon.png")
        try files.createDirectory(at: assets, withIntermediateDirectories: false)
        try Data([0, 1, 2]).write(to: icon)
        let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let tree = ProjectTreeItem.tree(paths: folder.paths, inventory: folder.inventory)
        let source = try #require(tree.first { $0.name == "Main.swift" })
        let art = try #require(tree.first { $0.name == "Art" })
        let item = try #require(art.children?.first)
        #expect(try folder.directory.location(ofResource: item).path == icon.path)
        for other in [source, art] {
            #expect(throws: ProjectError.unsafeFile) { try folder.directory.location(ofResource: other) }
        }
        let moved = root.deletingLastPathComponent().appendingPathComponent("Moved")
        try files.moveItem(at: assets, to: moved)
        try files.createSymbolicLink(at: assets, withDestinationURL: moved)
        #expect(throws: ProjectError.unsafeFile) { try folder.directory.location(ofResource: item) }
    }
}

@Test func optionalInventoryKeepsResourcesOutOfSourceSelectionAndEdits() throws {
    try inventoryFixture { root in
        let files = FileManager.default
        let image = "Resources/Cover.xcassets/Art.imageset/Cover.png"
        let resources = ["README.md", "LICENSE", "Resources/Title.txt", image, "Preview.shaker"]
        for path in resources {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0xff, 0, 2, 3]).write(to: url)
        }
        try files.createDirectory(at: root.appendingPathComponent("Empty/Notes"), withIntermediateDirectories: true)

        let plain = try #require(try SwiftPackageFolder(opening: root))
        #expect(plain.inventory == nil)
        var folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let inventory = try #require(folder.inventory)
        #expect(inventory.omission == nil)
        #expect(inventory.directories == [
            "Resources", "Resources/Cover.xcassets", "Resources/Cover.xcassets/Art.imageset", "Empty", "Empty/Notes",
        ])
        #expect(inventory.resourcePaths == Set(resources))
        #expect(folder.paths == plain.paths)
        #expect(folder.paths(forProduct: "Reader") == ["Package.swift", "Main.swift"])
        #expect(folder.paths(forProduct: "Reader") == plain.paths(forProduct: "Reader"))
        var draft = try folder.beginEditing("Main.swift")
        draft.draft = Data("unsaved".utf8)
        for path in resources + ["Empty/Notes"] {
            #expect(throws: ProjectError.unsafeFile) { try folder.open(path) }
            #expect(throws: ProjectError.unsafeFile) { try folder.beginEditing(path) }
            #expect(throws: ProjectError.unsafeFile) { try folder.storeDraft(draft, at: path) }
        }
        #expect(folder.unsavedCount == 0)

        let tree = ProjectTreeItem.tree(paths: folder.paths, inventory: inventory)
        #expect(tree.map(\.name) == ["Package.swift", "Empty", "Resources", "LICENSE", "Main.swift", "Preview.shaker", "README.md"])
        #expect(tree.filter(\.isResource).map(\.name) == ["LICENSE", "Preview.shaker", "README.md"])
        #expect(tree.first { $0.name == "Empty" }?.children?.first?.children == [])
        for query in ["", "NOTÉS", "rÉsourcEs", "Cover.xcassets/Art", "png", "Main", "missing"] {
            #expect(ProjectTreeItem.filtered(tree, filter: query)
                == ProjectTreeItem.tree(paths: folder.paths, inventory: inventory, filter: query))
        }
        let match = ProjectTreeItem.filtered(tree, filter: "png")
        let leaf = try #require(match.first?.children?.first?.children?.first?.children?.first)
        #expect(leaf.path == image)
        #expect(leaf.isResource)
        #expect(leaf.children == nil)
    }
}

@Test func inventoryIgnoresLinksAndBuildOutputsEvenWhenTheManifestIsUnsupported() throws {
    try inventoryFixture { root in
        let files = FileManager.default
        let parent = root.deletingLastPathComponent()
        let outside = parent.appendingPathComponent("outside.txt")
        try Data().write(to: outside)
        try files.createSymbolicLink(at: root.appendingPathComponent("Outside"), withDestinationURL: parent)
        try files.createSymbolicLink(at: root.appendingPathComponent("Alias.txt"), withDestinationURL: outside)
        for name in [".build", ".git", "build", "bazel-out", "DerivedData", "node_modules", "Pods", "Carthage"] {
            let generated = root.appendingPathComponent("Resources/\(name)")
            try files.createDirectory(at: generated, withIntermediateDirectories: true)
            try Data().write(to: generated.appendingPathComponent("Generated.swift"))
            try Data().write(to: generated.appendingPathComponent("Generated.bin"))
        }
        try Data().write(to: root.appendingPathComponent("Resources/.secret"))
        try Data().write(to: root.appendingPathComponent("Resources/Book.json"))
        let manifest = """
        import PackageDescription
        let package = Package(name: "Books", targets: [.executableTarget(name: "App",
            resources: [.process("Resources"), .copy("../outside.txt")])])
        fatalError("Never evaluate this manifest")
        """
        try Data(manifest.utf8).write(to: root.appendingPathComponent("Package.swift"))
        let directory = try #require(try PackageDirectory(opening: root))
        let folder = try #require(try SwiftPackageFolder(opening: directory, includingResources: true))
        #expect(folder.summary == nil)
        #expect(folder.inventory?.resourcePaths == ["Resources/Book.json"])
        #expect(folder.inventory?.directories == ["Resources"])
        #expect(folder.paths == ["Package.swift", "Main.swift"])
    }
}

@Test func inventoryRefreshPreservesTheCheckoutAndMissingDraftAcrossResourceChanges() throws {
    try inventoryFixture { root in
        let files = FileManager.default
        var folder = try #require(try SwiftPackageFolder(opening: root))
        var draft = try folder.beginEditing("Main.swift")
        draft.draft = Data("unsaved".utf8)
        try folder.storeDraft(draft, at: "Main.swift")
        try files.removeItem(at: draft.file)
        try files.createDirectory(at: draft.file, withIntermediateDirectories: false)
        folder = try folder.refreshed(includingResources: true)
        #expect(folder.inventory?.directories == ["Main.swift"])
        let empty = ProjectTreeItem.tree(paths: folder.paths + folder.missingDrafts, inventory: folder.inventory)
        #expect(ProjectTreeItem.filtered(empty, filter: "Main.swift/").isEmpty)
        try Data().write(to: draft.file.appendingPathComponent("Text.txt"))
        folder = try folder.refreshed()
        #expect(folder.inventory?.resourcePaths == ["Main.swift/Text.txt"])
        #expect(folder.missingDrafts == ["Main.swift"])
        let paths = folder.paths + folder.missingDrafts
        let tree = ProjectTreeItem.tree(paths: paths, inventory: folder.inventory)
        #expect(tree.map(\.id) == ["Package.swift", "Main.swift/", "Main.swift"])
        let filtered = ProjectTreeItem.filtered(tree, filter: "text")
        #expect(filtered.map(\.id) == ["Main.swift/"])
        #expect(filtered.first?.children?.first?.isResource == true)
        #expect(ProjectTreeItem.tree(paths: paths, inventory: folder.inventory, filter: "text") == filtered)
        #expect(try folder.refreshed(includingResources: false).inventory == nil)

        let moved = root.deletingLastPathComponent().appendingPathComponent("Moved")
        try files.moveItem(at: root, to: moved)
        try files.copyItem(at: moved, to: root)
        #expect(throws: ProjectError.conflict) { try folder.refreshed() }
        #expect(try folder.beginEditing("Main.swift").draft == draft.draft)
    }
}

@Test func oversizedInventoryFallsBackToTheCompleteSwiftIndex() throws {
    try inventoryFixture { root in
        let assets = root.appendingPathComponent("Assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: false)
        for index in 0..<PackageInventory.entryLimit {
            try Data().write(to: assets.appendingPathComponent("\(index).png"))
        }
        try Data().write(to: assets.appendingPathComponent("Colors.swift"))
        let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        #expect(folder.inventory?.omission == .tooLarge)
        #expect(folder.inventory?.directories == [])
        #expect(folder.inventory?.resourcePaths == [])
        #expect(folder.paths == ["Package.swift", "Assets/Colors.swift", "Main.swift"])
        #expect(folder.paths(forProduct: "Reader") == folder.paths)
        #expect(try folder.open("Assets/Colors.swift").isSwift)
    }
}

@Test func equivalentResourceNamesDoNotHideSwiftSources() throws {
    try inventoryFixture { root in
        let composed = root.appendingPathComponent("Café.txt")
        let decomposed = root.appendingPathComponent("Cafe\u{301}.txt")
        try Data().write(to: composed)
        // Some volumes canonicalize both spellings to one item.
        guard !FileManager.default.fileExists(atPath: decomposed.path) else { return }
        try Data().write(to: decomposed)
        let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        #expect(folder.inventory?.omission == .ambiguousName)
        #expect(folder.inventory?.resourcePaths == [])
        #expect(try folder.open("Main.swift").isSwift)
    }
}

@Test func nestedInventoryRespectsTheOriginalPackageDepthLimit() throws {
    try inventoryFixture { root in
        let deepest = root.appendingPathComponent(String(repeating: "D/", count: 64))
        try FileManager.default.createDirectory(at: deepest, withIntermediateDirectories: true)
        let folder = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        #expect(folder.inventory?.directories.count == 64)
        try FileManager.default.createDirectory(at: deepest.appendingPathComponent("TooDeep"), withIntermediateDirectories: false)
        #expect(throws: SwiftPackageFolder.IndexError.self) { try folder.refreshed() }
    }
}

@Test func cancelledInventoryDoesNotStartIndexing() async {
    let selection = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try SwiftPackageFolder(opening: selection, includingResources: true)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}
