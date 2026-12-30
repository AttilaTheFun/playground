import Foundation
import ShakerWorkspace
import Testing
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

private func fixture(_ test: (URL, URL) throws -> Void) throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Games/Ski")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    try Data("start".utf8).write(to: folder.appendingPathComponent("Main.swift"))
    try test(root.resolvingSymlinksInPath(), folder.resolvingSymlinksInPath())
}

@Test func shareRequiresTheSameSavedBytesInTheEditorAndCheckout() throws {
    try fixture { _, folder in
        let file = folder.appendingPathComponent("Main.swift")
        let saved = "// café"
        let different = "// cafe\u{301}"
        try Data(saved.utf8).write(to: file)
        let project = try ProjectFile(opening: file)
        #expect(project.savedPlayerSource(matching: saved) == Data(saved.utf8))
        #expect(project.savedPlayerSource(matching: different) == nil)
        try Data(different.utf8).write(to: file, options: .atomic)
        #expect(project.savedPlayerSource(matching: saved) == nil)
        for name in ["Package.swift", "Package@swift-6.0.swift"] {
            let manifest = folder.appendingPathComponent(name)
            try Data(saved.utf8).write(to: manifest)
            #expect(try ProjectFile(opening: manifest).savedPlayerSource(matching: saved) == nil)
        }
    }
}

@Test func repositoryIsNotTheEditRoot() throws {
    try fixture { root, folder in
        let project = try ProjectFile(opening: folder)
        let marker = root.appendingPathComponent(".git")
        try Data("gitdir: /outside".utf8).write(to: marker)
        #expect(project.repository?.path == root.path)
        #expect(project.root.path == folder.path)
        try Data().write(to: folder.appendingPathComponent("Scene.shaker"))
        #expect(throws: ProjectError.self) { try ProjectFile(opening: folder) }
        #expect(try ProjectFile(opening: project.file).isSwift)
        let scene = try ProjectFile(opening: folder, sceneOnly: true)
        #expect(scene.file.lastPathComponent == "Scene.shaker")
        #expect(throws: ProjectError.self) { try ProjectFile(opening: project.file, sceneOnly: true) }
    }
}

@Test func repositorySearchFinishesOutsideACheckout() throws {
    try fixture { _, folder in
        try Data("import PackageDescription".utf8).write(to: folder.appendingPathComponent("Package.swift"))
        let source = try ProjectFile(opening: folder.appendingPathComponent("Main.swift"))
        let package = try #require(try SwiftPackageFolder(opening: folder))
        #expect(package.repository == source.repository)
        // A test runner can put its temp directory under an actual checkout.
        if let repository = package.repository {
            #expect(folder.pathComponents.starts(with: repository.pathComponents))
            #expect(FileManager.default.fileExists(atPath: repository.appendingPathComponent(".git").path))
        }
    }
}

@Test func savesAndRefreshesProtectBothWriters() throws {
    try fixture { _, folder in
        var local = try ProjectFile(opening: folder)
        var other = local
        other.draft = Data("new".utf8)
        try other.save()
        #expect(try local.refresh())
        #expect(local.draft == other.draft)
        local.draft = Data("local".utf8)
        other.draft = Data("remote".utf8)
        try other.save()
        #expect(throws: ProjectError.self) { try local.save() }
        #expect(local.hasUnsavedChanges)
        #expect(local.draft == Data("local".utf8))
        #expect(try Data(contentsOf: local.file) == other.draft)
        local.draft = other.draft
        try local.save()
        #expect(!local.hasUnsavedChanges)
    }
}

@Test func refusesRetargetedEntry() throws {
    try fixture { root, folder in
        var local = try ProjectFile(opening: folder)
        let external = root.appendingPathComponent("Other.swift")
        try local.original.write(to: external)
        try FileManager.default.removeItem(at: local.file)
        try FileManager.default.createSymbolicLink(at: local.file, withDestinationURL: external)
        local.draft = Data("change".utf8)
        #expect(throws: ProjectError.self) { try local.save() }
        #expect(throws: ProjectError.self) { try ProjectFile(opening: folder) }
        #expect(try Data(contentsOf: external) == local.original)
    }
}

#if canImport(Darwin) || canImport(Glibc)
@Test func concurrentSaveKeepsTheDraftAndDoesNotWriteASecondFile() throws {
    try fixture { _, folder in
        var writer = try ProjectFile(opening: folder)
        writer.draft = Data("mine".utf8)
        let other = try FileHandle(forReadingFrom: writer.file)
        do {
            defer { try? other.close() }
            try #require(flock(other.fileDescriptor, LOCK_EX | LOCK_NB) == 0)
            #expect(throws: ProjectError.busy) { try writer.save() }
            #expect(writer.hasUnsavedChanges)
            #expect(writer.draft == Data("mine".utf8))
            #expect(try Data(contentsOf: writer.file) == Data("start".utf8))
        }
        try writer.save()
        #expect(!writer.hasUnsavedChanges)
        #expect(try Data(contentsOf: writer.file) == Data("mine".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Main.swift"])
    }
}
#endif

@Test func packageIndexPrefersManifestAndKeepsTargetsSeparate() throws {
    try fixture { root, folder in
        let manager = FileManager.default
        let marker = root.appendingPathComponent(".git")
        try Data("gitdir: /outside".utf8).write(to: marker)
        #expect(try SwiftPackageFolder(opening: folder) == nil)
        let manifest = folder.appendingPathComponent("Package.swift")
        let code = Data("fatalError(\"Do not evaluate the manifest\")".utf8)
        try code.write(to: manifest)
        #expect(try SwiftPackageFolder(opening: manifest) == nil)
        for dir in ["Sources/Game", "Sources/Controls", "Tests/Game", ".build", "bazel-out", ".git", "build"] {
            let target = folder.appendingPathComponent(dir)
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
            try Data(dir.utf8).write(to: target.appendingPathComponent("Model.swift"))
        }
        let package = try #require(try SwiftPackageFolder(opening: folder))
        let checkout = try #require(package.repository)
        #expect(checkout.path.utf8.elementsEqual(root.path.utf8))
        #expect(package.summary == nil)
        #expect(package.paths == [
            "Package.swift", "Main.swift", "Sources/Controls/Model.swift",
            "Sources/Game/Model.swift", "Tests/Game/Model.swift",
        ])
        #expect(try package.open("Sources/Game/Model.swift").original == Data("Sources/Game".utf8))
        #expect(try package.open("Package.swift").original == code)
        #expect(throws: ProjectError.self) { try package.open(".build/Model.swift") }
        #expect(throws: ProjectError.self) { try package.open("../Main.swift") }
        #expect(try Data(contentsOf: manifest) == code)
    }
}

@Test func packageSummaryReadsLiteralProductsAndRefreshesWithoutResolvingPaths() throws {
    try fixture { _, folder in
        let manifest = folder.appendingPathComponent("Package.swift")
        let source = """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(
            name: "Ski",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [
                .executable(name: "Rider", targets: ["App"]),
                .library(name: "Game", targets: ["Game"]),
            ],
            dependencies: [],
            targets: [
                // .executableTarget(name: "Ignored"),
                .target(name: "Game", path: ".", exclude: ["Tests"], sources: ["Main.swift"]),
                .executableTarget(name: "App", dependencies: ["Game"]),
                .executableTarget(name: "Coach", path: "Tools/Coach"),
                .testTarget(name: "GameTests", dependencies: ["Game"]),
            ]
        )
        """
        try Data(source.utf8).write(to: manifest)
        let package = try #require(try SwiftPackageFolder(opening: folder))
        #expect(package.summary?.name == "Ski")
        #expect(package.summary?.executables == ["Coach", "Rider"])
        #expect(package.paths == ["Package.swift", "Main.swift"])
        #expect(try package.open("Package.swift").isPlayerSource == false)
        #expect(try package.open("Main.swift").isPlayerSource)
        let replacement = source.replacingOccurrences(of: "Rider", with: "Slalom")
        try Data(replacement.utf8).write(to: manifest)
        #expect(try package.refreshed().summary?.executables == ["Coach", "Slalom"])
    }
}

@Test func unsupportedManifestsAreTextOnlyAndCannotExpandTheFileIndex() throws {
    try fixture { root, folder in
        let manifest = folder.appendingPathComponent("Package.swift")
        try Data("outside".utf8).write(to: root.appendingPathComponent("Outside.swift"))
        let literal = """
        import PackageDescription
        let package = Package(name: "App", targets: [.executableTarget(name: "App", path: "Sources")])
        """
        for source in [
            literal + "\nfatalError()",
            literal + String(repeating: " ", count: 65_536),
            literal.replacingOccurrences(of: "Sources", with: "../../Outside.swift"),
            literal.replacingOccurrences(of: "Sources", with: "/tmp"),
            literal.replacingOccurrences(of: "Sources", with: "Inputs//App"),
            literal.replacingOccurrences(of: "Sources", with: "Hidden\\(suffix)"),
            literal.replacingOccurrences(of: "path:", with: "plugins:"),
            literal.replacingOccurrences(of: ".executableTarget", with: ".macro"),
            literal.replacingOccurrences(of: "targets:", with: "dependencies: [.package(url: remote)], targets:"),
            "#if DEBUG\n" + literal + "\n#endif",
        ] {
            try Data(source.utf8).write(to: manifest)
            let package = try #require(try SwiftPackageFolder(opening: folder))
            #expect(package.summary == nil)
            #expect(package.paths == ["Package.swift", "Main.swift"])
            #expect(try package.open("Package.swift").original == Data(source.utf8))
        }
    }
}

@Test func packageBrowserSkipsLinksAndRejectsReplacedFolders() throws {
    try fixture { root, folder in
        let manager = FileManager.default
        let external = root.appendingPathComponent("Outside")
        let sources = folder.appendingPathComponent("Sources")
        try Data().write(to: folder.appendingPathComponent("Package.swift"))
        for dir in [external, sources] {
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data().write(to: dir.appendingPathComponent("App.swift"))
        }
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Link"), withDestinationURL: external)
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Link.swift"),
                                       withDestinationURL: external.appendingPathComponent("App.swift"))
        let package = try #require(try SwiftPackageFolder(opening: folder))
        #expect(package.paths == ["Package.swift", "Main.swift", "Sources/App.swift"])
        try manager.removeItem(at: sources)
        try manager.createSymbolicLink(at: sources, withDestinationURL: external)
        #expect(throws: ProjectError.self) { try package.open("Sources/App.swift") }
    }
}

@Test func aPackageDraftStaysWithItsExactDirectorySpelling() throws {
    try fixture { _, folder in
        let manager = FileManager.default
        let first = folder.appendingPathComponent("Caf\u{e9}")
        let second = folder.appendingPathComponent("Cafe\u{301}")
        try manager.createDirectory(at: first, withIntermediateDirectories: false)
        // Some volumes treat both spellings as one directory.
        guard !manager.fileExists(atPath: second.path) else { return }
        try Data().write(to: folder.appendingPathComponent("Package.swift"))
        let original = Data("// first".utf8)
        try original.write(to: first.appendingPathComponent("App.swift"))
        var package = try #require(try SwiftPackageFolder(opening: folder))
        let path = "Caf\u{e9}/App.swift"
        var file = try package.beginEditing(path)
        file.draft = Data("// local edit".utf8)
        try package.storeDraft(file, at: path)

        try manager.moveItem(at: first, to: second)
        #expect(throws: SwiftPackageFolder.IndexError.self) { try package.refreshed() }
        try manager.createSymbolicLink(at: first, withDestinationURL: second)
        #expect(throws: ProjectError.self) { try package.open(path) }
        var recovered = try package.beginEditing(path)
        #expect(throws: ProjectError.self) { try recovered.save() }
        #expect(recovered.draft == file.draft)
        #expect(try Data(contentsOf: second.appendingPathComponent("App.swift")) == original)
    }
}

@Test func switchingFilesKeepsBothDraftsAndTheirOriginalRevisions() throws {
    try fixture { _, folder in
        let manifest = folder.appendingPathComponent("Package.swift")
        try Data("// package".utf8).write(to: manifest)
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("local main".utf8)
        try package.storeDraft(main, at: "Main.swift")
        var second = try package.beginEditing("Package.swift")
        second.draft = Data("// edited manifest".utf8)
        try package.storeDraft(second, at: "Package.swift")
        #expect(package.unsavedCount == 2)
        #expect(try Data(contentsOf: main.file) == Data("start".utf8))
        #expect(try Data(contentsOf: manifest) == Data("// package".utf8))

        // An agent commits a different revision while both edits are off screen.
        let remote = Data("changed by agent".utf8)
        try remote.write(to: main.file, options: .atomic)
        var back = try package.beginEditing("Main.swift")
        #expect(back.original == Data("start".utf8))
        #expect(back.draft == main.draft)
        #expect(throws: ProjectError.self) { try back.save() }
        #expect(try Data(contentsOf: main.file) == remote)
        #expect(back.draft == main.draft)
        try package.storeDraft(back, at: "Main.swift")

        var saved = try package.beginEditing("Package.swift")
        try saved.save()
        try package.storeDraft(saved, at: "Package.swift")
        #expect(try Data(contentsOf: manifest) == second.draft)
        #expect(package.unsavedCount == 1)
        #expect(package.hasDraft("Main.swift"))
        #expect(!package.hasDraft("Package.swift"))
        #expect(try Data(contentsOf: main.file) == remote)
    }
}

@Test func switchedDraftSurvivesRemovalAndCannotMoveToAnotherPath() throws {
    try fixture { _, folder in
        try Data().write(to: folder.appendingPathComponent("Package.swift"))
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("recover this".utf8)
        #expect(throws: ProjectError.self) { try package.storeDraft(main, at: "Package.swift") }
        try package.storeDraft(main, at: "Main.swift")
        try FileManager.default.removeItem(at: main.file)
        var recovered = try package.beginEditing("Main.swift")
        #expect(recovered.draft == main.draft)
        #expect(throws: (any Error).self) { try recovered.save() }
        #expect(recovered.hasUnsavedChanges)
        #expect(!FileManager.default.fileExists(atPath: main.file.path))
        // Undoing back to the base bytes discards only this draft.
        recovered.draft = recovered.original
        try package.storeDraft(recovered, at: "Main.swift")
        #expect(package.unsavedCount == 0)
    }
}

@Test func aLooseFileAtTheSamePathCannotReplaceAParkedPackageEdit() throws {
    try fixture { _, root in
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        var package = try #require(try SwiftPackageFolder(opening: root))
        var edit = try package.beginEditing("Main.swift")
        edit.draft = Data("work in progress".utf8)
        try package.storeDraft(edit, at: "Main.swift")
        let separate = try ProjectFile(opening: edit.file)
        #expect(throws: ProjectError.unsafeFile) { try package.storeDraft(separate, at: "Main.swift") }
        #expect(try package.beginEditing("Main.swift").draft == edit.draft)
    }
}

@Test func aReplacementCheckoutCannotInheritDraftsEvenWhenAllFilesMatch() throws {
    try fixture { root, folder in
        let files = FileManager.default
        try Data("// original manifest".utf8).write(to: folder.appendingPathComponent("Package.swift"))
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("recover this".utf8)
        try package.storeDraft(main, at: "Main.swift")
        var manifest = try package.beginEditing("Package.swift")
        manifest.draft = Data("// unsaved".utf8)

        let moved = root.appendingPathComponent("Moved")
        try files.moveItem(at: folder, to: moved)
        try files.copyItem(at: moved, to: folder)
        var replacement = try #require(try SwiftPackageFolder(opening: folder))
        #expect(throws: ProjectError.conflict) { try package.refreshed() }
        #expect(throws: ProjectError.conflict) { try package.open("Main.swift") }
        #expect(main.savedPlayerSource(matching: "start") == nil)
        #expect(throws: ProjectError.conflict) { try main.refresh() }
        #expect(throws: ProjectError.conflict) { try main.save() }
        #expect(throws: ProjectError.conflict) { try manifest.save() }
        #expect(throws: ProjectError.unsafeFile) { try replacement.storeDraft(main, at: "Main.swift") }
        var recovery = try package.beginEditing("Main.swift")
        #expect(recovery.draft == Data("recover this".utf8))
        #expect(throws: ProjectError.conflict) { try recovery.save() }
        #expect(try replacement.open("Main.swift").original == Data("start".utf8))
        #expect(try replacement.open("Package.swift").original == Data("// original manifest".utf8))

        try package.storeDraft(recovery, at: "Main.swift")
        try files.removeItem(at: folder)
        try files.moveItem(at: moved, to: folder)
        package = try package.refreshed()
        var restored = try package.beginEditing("Main.swift")
        #expect(restored.draft == main.draft)
        try restored.save()
        #expect(try Data(contentsOf: main.file) == main.draft)
    }
}

@Test func projectOutlineSortsTheRootManifestThenFoldersAndFilesNumerically() throws {
    let paths = [
        "Kit10/App.swift", "File10.swift", "alpha/Package.swift", "Kit2/App.swift",
        "alpha/file10.swift", "alpha/Views/Item.swift", "alpha/file2.swift",
        "File2.swift", "Package.swift", "A.swift", "Kit2/App.swift",
    ]
    let tree = ProjectTreeItem.tree(paths: paths)
    #expect(tree == ProjectTreeItem.tree(paths: paths.reversed()))
    #expect(tree.map(\.name) == ["Package.swift", "alpha", "Kit2", "Kit10", "A.swift", "File2.swift", "File10.swift"])
    #expect(tree.map(\.id) == tree.map(\.path))
    #expect(tree.first?.children == nil)
    let nested = try #require(tree.first { $0.name == "alpha" }?.children)
    #expect(nested.map(\.name) == ["Views", "file2.swift", "file10.swift", "Package.swift"])
    #expect(nested.first?.children?.first?.id == "alpha/Views/Item.swift")
    #expect(nested.last?.children == nil)
    #expect(tree.compactMap { $0.children?.first?.id } == ["alpha/Views", "Kit2/App.swift", "Kit10/App.swift"])
    #expect(tree.first { $0.name == "Kit2" }?.children?.count == 1)
}

@Test func projectOutlineSearchKeepsOnlyMatchingPathsAndTheirAncestors() throws {
    let search = "Reader/Books/Search.swift"
    let cover = "Reader/Shelf/Cover.swift"
    let title = "Library/Sources/Catalog/Title.swift"
    let accented = "Cafe\u{301}/Cœur.swift"
    let paths = ["Package.swift", search, cover, "Reader/Shelf/Label.swift", title, accented]
    let filtered = ProjectTreeItem.tree(paths: paths, filter: "BOOKS/seárch")
    #expect(filtered.map(\.id) == ["Reader"])
    let folders = try #require(filtered.first?.children)
    #expect(folders.map(\.id) == ["Reader/Books"])
    #expect(folders.first?.children?.map(\.id) == [search])
    let matchingFolder = ProjectTreeItem.tree(paths: paths, filter: "SHELF")
    #expect(matchingFolder.first?.children?.first?.children?.map(\.id) == [cover, "Reader/Shelf/Label.swift"])
    let dependency = ProjectTreeItem.tree(paths: paths, filter: "catalog/ti")
    #expect(dependency.first?.children?.first?.children?.first?.children?.first?.id == title)
    let file = try #require(ProjectTreeItem.tree(paths: paths, filter: "CAFE").first?.children?.first)
    #expect(file.path.utf8.elementsEqual(accented.utf8))
    #expect(ProjectTreeItem.tree(paths: paths, filter: "nowhere").isEmpty)
    #expect(ProjectTreeItem.tree(paths: []).isEmpty)
}

@Test func aMissingDraftAndItsReplacementFolderRemainDistinctInTheOutline() throws {
    try fixture { _, root in
        let files = FileManager.default
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        var folder = try #require(try SwiftPackageFolder(opening: root))
        var draft = try folder.beginEditing("Main.swift")
        draft.draft = Data("unfinished".utf8)
        try folder.storeDraft(draft, at: "Main.swift")
        try files.removeItem(at: draft.file)
        try files.createDirectory(at: draft.file, withIntermediateDirectories: false)
        try Data("replacement".utf8).write(to: draft.file.appendingPathComponent("App.swift"))
        folder = try folder.refreshed()
        let paths = Array(folder.missingDrafts) + folder.paths
        let matching = ProjectTreeItem.tree(paths: paths, filter: "main")
        #expect(matching.map(\.id) == ["Main.swift/", "Main.swift"])
        #expect(matching.first?.children?.first?.id == "Main.swift/App.swift")
        let childOnly = ProjectTreeItem.tree(paths: paths, filter: "App.swift")
        #expect(childOnly.map(\.id) == ["Main.swift/"])
        let leaf = try #require(matching.last)
        #expect(leaf.children == nil)
        #expect(try folder.beginEditing(leaf.id).draft == draft.draft)
    }
}

@Test func projectOutlineBoundsNestingAndSkipsMalformedPaths() {
    let deepest = String(repeating: "A/", count: 64) + "Fine.swift"
    let paths = [deepest, "B/" + deepest, "Bad//File.swift", "../outside.swift", "/absolute.swift",
                 "Bad/./File.swift", "Bad/../File.swift", "Bad\0File.swift", "Bad/", ""]
    var level = ProjectTreeItem.tree(paths: paths)
    for _ in 0..<64 {
        #expect(level.map(\.name) == ["A"])
        level = level.first?.children ?? []
    }
    #expect(level.map(\.path) == [deepest])
}

@Test func packageRefreshShowsNewFilesWithoutMovingEditsToRenamedFiles() throws {
    try fixture { _, folder in
        let manager = FileManager.default
        let manifest = folder.appendingPathComponent("Package.swift")
        try Data("// current package".utf8).write(to: manifest)
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("my changes".utf8)
        try package.storeDraft(main, at: "Main.swift")
        var settings = try package.beginEditing("Package.swift")
        settings.draft = Data("// local settings".utf8)
        try package.storeDraft(settings, at: "Package.swift")

        let renamed = folder.appendingPathComponent("Game.swift")
        try manager.moveItem(at: main.file, to: renamed)
        try Data("// remote settings".utf8).write(to: manifest, options: .atomic)
        try Data("new file".utf8).write(to: folder.appendingPathComponent("Actions.swift"))
        package = try package.refreshed()
        #expect(package.paths == ["Package.swift", "Actions.swift", "Game.swift"])
        #expect(package.missingDrafts == ["Main.swift"])
        #expect(package.unsavedCount == 2)
        #expect(try package.open("Game.swift").original == main.original)
        #expect(try package.open("Actions.swift").original == Data("new file".utf8))
        #expect(throws: ProjectError.self) { try package.open("Main.swift") }

        var restored = try package.beginEditing("Main.swift")
        #expect(restored.draft == main.draft)
        #expect(throws: (any Error).self) { try restored.save() }
        try package.storeDraft(restored, at: "Main.swift")
        #expect(package.missingDrafts == ["Main.swift"])
        #expect(try Data(contentsOf: renamed) == main.original)
        #expect(!manager.fileExists(atPath: main.file.path))

        // Returning to the old branch must not silently rebase either draft.
        try Data("new Main".utf8).write(to: main.file)
        package = try package.refreshed()
        #expect(package.missingDrafts.isEmpty)
        var returned = try package.beginEditing("Main.swift")
        #expect(returned.draft == main.draft)
        #expect(throws: ProjectError.self) { try returned.save() }
        var changed = try package.beginEditing("Package.swift")
        #expect(changed.draft == settings.draft)
        #expect(throws: ProjectError.self) { try changed.save() }
        #expect(try Data(contentsOf: manifest) == Data("// remote settings".utf8))
        #expect(try Data(contentsOf: main.file) == Data("new Main".utf8))
    }
}

@Test func applyingBackgroundIndexKeepsEditsParkedAndSavedDuringScan() throws {
    try fixture { root, folder in
        try Data("// package".utf8).write(to: folder.appendingPathComponent("Package.swift"))
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("changes to save".utf8)
        try package.storeDraft(main, at: "Main.swift")
        var manifest = try package.beginEditing("Package.swift")
        manifest.draft = Data("// first save".utf8)
        try manifest.save()

        // A manifest save starts the detached scan. Park new typing with
        // Files, then save another file before the result is applied.
        let scanning = package
        manifest.draft = Data("// typed during scan".utf8)
        try package.storeDraft(manifest, at: "Package.swift")
        var saved = try package.beginEditing("Main.swift")
        try saved.save()
        try package.storeDraft(saved, at: "Main.swift")
        try Data().write(to: folder.appendingPathComponent("New.swift"))

        let result = try scanning.refreshed()
        #expect(result.hasDraft("Main.swift"))
        #expect(!result.hasDraft("Package.swift"))
        package = try package.adoptingIndex(of: result)
        #expect(package.paths.contains("New.swift"))
        #expect(package.unsavedCount == 1)
        #expect(!package.hasDraft("Main.swift"))
        #expect(try package.open("Main.swift").original == main.draft)
        let parked = try package.beginEditing("Package.swift")
        #expect(parked.original == Data("// first save".utf8))
        #expect(parked.draft == manifest.draft)

        let other = root.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data().write(to: other.appendingPathComponent("Package.swift"))
        let unrelated = try #require(try SwiftPackageFolder(opening: other))
        #expect(throws: ProjectError.self) { try package.adoptingIndex(of: unrelated) }
    }
}

@Test func applyingBackgroundIndexRecomputesWhichDraftsAreMissing() throws {
    try fixture { _, folder in
        try Data().write(to: folder.appendingPathComponent("Package.swift"))
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        let scanning = package
        try FileManager.default.removeItem(at: main.file)
        let result = try scanning.refreshed()
        main.draft = Data("new edits".utf8)
        try package.storeDraft(main, at: "Main.swift")
        package = try package.adoptingIndex(of: result)
        #expect(package.missingDrafts == ["Main.swift"])
        #expect(try package.beginEditing("Main.swift").draft == main.draft)
    }
}

@Test func failedPackageRefreshRetainsDraftsAndRejectsRedirectedRoot() throws {
    try fixture { root, folder in
        let manager = FileManager.default
        let manifest = folder.appendingPathComponent("Package.swift")
        try Data().write(to: manifest)
        var package = try #require(try SwiftPackageFolder(opening: folder))
        var main = try package.beginEditing("Main.swift")
        main.draft = Data("draft".utf8)
        try package.storeDraft(main, at: "Main.swift")
        try manager.removeItem(at: manifest)
        #expect(throws: ProjectError.self) { try package.refreshed() }
        let elsewhere = root.appendingPathComponent("Other")
        try manager.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data().write(to: elsewhere.appendingPathComponent("Package.swift"))
        try Data("start".utf8).write(to: elsewhere.appendingPathComponent("Main.swift"))
        try manager.moveItem(at: folder, to: root.appendingPathComponent("Original"))
        try manager.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        #expect(throws: ProjectError.self) { try package.refreshed() }
        var recovered = try package.beginEditing("Main.swift")
        #expect(recovered.draft == main.draft)
        #expect(throws: ProjectError.self) { try recovered.save() }
        #expect(try Data(contentsOf: elsewhere.appendingPathComponent("Main.swift")) == main.original)
    }
}

@Test func productsFilterIndexedSourcesThroughSharedTargetsOnly() throws {
    try fixture { root, folder in
        let manifest = folder.appendingPathComponent("Package.swift")
        let source = """
        import PackageDescription
        let package = Package(
            name: "Examples",
            products: [
                .executable(name: "Slalom", targets: ["Player"]),
                .library(name: "Course", targets: ["Rules"]),
            ],
            dependencies: [.package(name: "Shaker", path: "../..")],
            targets: [
                .executableTarget(name: "Player", dependencies: ["Rules"], path: "Ski",
                    exclude: ["Tools"], sources: ["Main.swift", "Tools", "Sources"]),
                .executableTarget(name: "Coach", dependencies: ["Rules"]),
                .target(name: "Rules", dependencies: ["Core", .product(name: "Physics", package: "Shaker")]),
                .target(name: "Core"),
                .testTarget(name: "GameTests", dependencies: ["Rules"]),
            ])
        """
        let shared = ["Sources/Core/Base.swift", "Sources/Rules/Score.swift"]
        let player = ["Ski/Main.swift", "Ski/Sources/Run.swift"]
        let coach = ["Sources/Coach/View.swift"]
        let other = ["Sources/Core2/Other.swift", "Tests/GameTests/Case.swift", "Ski/Tools/Build.swift", "Ski/Old.swift"]
        for path in shared + player + coach + other {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try Data().write(to: root.appendingPathComponent("Outside.swift"))
        for dependency in [
            ".package(name: \"Shaker\", path: \"../..\")",
            ".package(path: \"../Shaker\")",
            ".package(url: \"https://github.com/AttilaTheFun/shaker.git\", exact: \"0.69.1\")",
        ] {
            let text = source.replacingOccurrences(of: ".package(name: \"Shaker\", path: \"../..\")", with: dependency)
            try Data(text.utf8).write(to: manifest)
            let folder = try #require(try SwiftPackageFolder(opening: folder))
            let summary = try #require(folder.summary)
            #expect(summary.executables == ["Coach", "Slalom"])
            #expect(summary.executableTargets == ["Coach": "Coach", "Slalom": "Player"])
            #expect(summary.libraries == ["Course": ["Rules"]])
            #expect(summary.targets["Rules"]?.productsByPackage == ["Shaker": ["Physics"]])
            #expect(summary.sourcePaths(for: "Slalom", in: folder.paths) == player + shared)
            #expect(summary.sourcePaths(for: "Coach", in: folder.paths) == coach + shared)
            #expect(summary.sourcePaths(for: "Course", in: folder.paths) == shared)
            #expect(summary.sourcePaths(for: "Player", in: folder.paths).isEmpty)
            #expect(folder.paths(forProduct: "Slalom") == ["Package.swift"] + player + shared)
            #expect(folder.paths(forProduct: "Player") == nil)
            #expect(!folder.paths.contains("Outside.swift"))
            let data = try JSONEncoder().encode(summary)
            let json = String(decoding: data, as: UTF8.self)
            #expect(!json.contains("github.com"))
            #expect(!json.contains(".."))
        }
        for invalid in [
            source.replacingOccurrences(of: "package: \"Shaker\"", with: "package: \"Missing\""),
            source.replacingOccurrences(of: "path: \"Ski\"", with: "path: \"../..\""),
            source.replacingOccurrences(of: "targets: [\"Rules\"]", with: "targets: [\"Missing\"]"),
        ] {
            try Data(invalid.utf8).write(to: manifest)
            #expect(try SwiftPackageFolder(opening: folder)?.summary == nil)
        }
    }
}
