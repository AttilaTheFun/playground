import Foundation
import ShakerProjectLibrary
import ShakerWorkspace
import SwiftSQL
import Testing

private func fixture(_ body: (URL, String) throws -> Void) throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let root = directory.resolvingSymlinksInPath()
    try body(root, root.appendingPathComponent("Projects.sqlite").path)
}

private func package(_ name: String, in root: URL) throws -> URL {
    let folder = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("fatalError(\"Do not evaluate Package.swift\")".utf8).write(to: folder.appendingPathComponent("Package.swift"))
    return folder
}

@Test func aCatalogAlongsideTheSavedLibraryLeavesEditsChatsAndOptOutIntact() throws {
    try fixture { root, _ in
        let support = root.appendingPathComponent("shaker", isDirectory: true)
        let source = Data("print(\"my edits\")".utf8)
        let id = try ProjectCopies.save(source, in: support) { _ in }
        let index = support.appendingPathComponent("projects.json")
        let chat = support.appendingPathComponent(id + "/chat.json")
        let metadata = Data("""
            {"projects":[{"id":"\(id)","name":"Reader"}],"selection":"\(id)","seenTemplates":["Counter"]}
            """.utf8)
        let history = Data(#"[{"text":"keep this history"}]"#.utf8)
        try metadata.write(to: index)
        try history.write(to: chat)
        _ = try ExampleLibrary.install(in: support) { ["Package.swift": "// samples"] }
        try ExampleLibrary.delete(in: support)

        let folder = try package("Reader", in: root)
        let path = support.appendingPathComponent("ProjectLibrary.sqlite").path
        let catalog = try ProjectLibrary(path: path)
        #expect(try catalog.snapshot().projects.isEmpty)
        let external = try catalog.open(folder)
        let reopened = try ProjectLibrary(path: path)
        #expect(try reopened.snapshot().projects == [external])
        try reopened.remove(external)
        #expect(try ProjectLibrary(path: path).snapshot().projects.isEmpty)
        #expect(try Data(contentsOf: index) == metadata)
        #expect(try Data(contentsOf: chat) == history)
        #expect(try ProjectCopies.savedSource(id: id, in: support) == source)
        #expect(ProjectCopies.unindexed(in: support, excluding: [id]).isEmpty)
        #expect(try ExampleLibrary.install(in: support) { Issue.record("Unexpected reseed"); return [:] } == nil)
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent(id + "/Package.swift").path))
    }
}

@Test func bookmarkResolutionMustGrantTheExactRegisteredFolder() throws {
    try fixture { root, path in
        let files = FileManager.default
        let library = try ProjectLibrary(path: path)
        let left = try package("left/Reader", in: root)
        let right = try package("right/Reader", in: root)
        let alias = root.appendingPathComponent("Alias")
        try files.createSymbolicLink(at: alias, withDestinationURL: left)
        let original = try library.open(alias, bookmark: Data([1]))
        #expect(try ProjectLibrary.checkedFolder(for: original, granted: alias).path == left.path)
        try files.removeItem(at: alias)
        try files.createSymbolicLink(at: alias, withDestinationURL: right)
        #expect(throws: ProjectLibrary.Failure.changedFolder) {
            try ProjectLibrary.checkedFolder(for: original, granted: alias)
        }
        #expect(try library.snapshot().projects == [original])

        let renewed = try library.relink(original, to: left, bookmark: Data([2]))
        #expect(renewed.id == original.id && renewed.revision > original.revision)
        #expect(throws: ProjectLibrary.Failure.conflict) { try library.remove(original) }
        let afterRestart = try ProjectLibrary(path: path)
        #expect(try afterRestart.snapshot().selected?.bookmark == Data([2]))
        let parked = root.appendingPathComponent("offline")
        try files.moveItem(at: left, to: parked)
        try afterRestart.remove(renewed)
        try files.moveItem(at: parked, to: left)
        #expect(try ProjectLibrary(path: path).snapshot().projects.isEmpty)
        #expect(files.fileExists(atPath: left.appendingPathComponent("Package.swift").path))
    }
}

@Test func aCatalogSymlinkCannotInitializeSomeOtherFile() throws {
    try fixture { root, path in
        let unrelated = root.appendingPathComponent("Unrelated")
        try Data().write(to: unrelated)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: unrelated.path)
        #expect(throws: ProjectLibrary.Failure.invalidPath) { try ProjectLibrary(path: path) }
        #expect(try Data(contentsOf: unrelated).isEmpty)
    }
}

@Test func reopeningUsesTheCurrentGrantWithinTheSelectedCheckoutOnly() throws {
    try fixture { root, path in
        let catalog = try ProjectLibrary(path: path)
        let otherWindow = try ProjectLibrary(path: path)
        let folder = try package("Nested", in: root)
        try Data("gitdir: /outside".utf8).write(to: root.appendingPathComponent(".git"))
        try Data("let n = 1".utf8).write(to: folder.appendingPathComponent("Main.swift"))
        try Data().write(to: folder.appendingPathComponent("README.md"))
        let row = try catalog.open(folder, bookmark: Data([1]))
        let another = try catalog.open(package("Other", in: root))
        let indexed = try catalog.reopen(row, granted: folder)
        #expect(indexed.inventory == nil)
        let full = try catalog.reopen(row, granted: folder, includingResources: true)
        #expect(full.directory.identity == indexed.directory.identity)
        #expect(full.paths == indexed.paths)
        #expect(full.inventory?.resourcePaths == ["README.md"])
        #expect(full.repository == nil)
        #expect(throws: ProjectError.unsafeFile) { try full.open("README.md") }
        #expect(indexed.repository == nil)
        #expect(try indexed.open("Main.swift").repository == nil)
        #expect(try indexed.refreshed().repository == nil)
        #expect(try catalog.snapshot().selected == another)
        #expect(throws: ProjectLibrary.Failure.changedFolder) {
            try catalog.reopen(row, granted: URL(fileURLWithPath: another.path))
        }
        let renewed = try otherWindow.relink(row, to: folder, bookmark: Data([2]))
        #expect(throws: ProjectLibrary.Failure.conflict) { try catalog.reopen(row, granted: folder) }
        #expect(throws: ProjectLibrary.Failure.conflict) {
            try catalog.reopen(row, granted: folder, includingResources: true)
        }
        let worktree = folder.appendingPathComponent(".git")
        try Data("gitdir: ../main/.git/worktrees/nested".utf8).write(to: worktree)
        #expect(try indexed.refreshed().repository?.path == folder.path)
        #expect(try catalog.reopen(renewed, granted: folder).repository?.path == folder.path)
        try otherWindow.remove(renewed)
        #expect(throws: ProjectLibrary.Failure.missing) { try catalog.reopen(renewed, granted: folder) }
    }
}

@Test func aCheckoutCanChangeFilesInPlaceWithoutLosingItsGrant() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let worktree = try package("reader", in: root)
        let gitfile = worktree.appendingPathComponent(".git")
        try Data("gitdir: ../main/.git/worktrees/reader\n".utf8).write(to: gitfile)
        let original = try library.open(worktree, bookmark: Data([255, 0, 1]))
        try Data("// new branch".utf8).write(to: worktree.appendingPathComponent("Package.swift"), options: .atomic)
        try Data("let next = 1".utf8).write(to: worktree.appendingPathComponent("Next.swift"))
        let restarted = try ProjectLibrary(path: path)
        let project = try #require(try restarted.snapshot().selected)
        let directory = try ProjectLibrary.checkedFolder(for: project, granted: worktree)
        #expect(project == original)
        #expect(try restarted.open(directory) == original)
        let package = try #require(try SwiftPackageFolder(opening: directory))
        #expect(package.repository?.path == worktree.path)
        #expect(package.paths == ["Package.swift", "Next.swift"])
    }
}

/// Simulate build 6 observing the same inode on a previous mount.
private func previousMount(_ project: ProjectLibrary.Project, at folder: URL) throws -> String {
    let directory = try #require(try PackageDirectory(opening: folder))
    let live = directory.identity.split(separator: ":")
    let identity = try #require(project.directoryIdentity)
    let stored = identity.split(separator: ":")
    try #require(stored.count == 4 && live.count >= 2)
    #expect(stored[1] == live[1])
    #if canImport(Darwin)
    let value = try #require(try folder.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
    #expect(UUID(uuidString: String(stored[0])) == UUID(uuidString: value))
    #expect(stored.dropFirst() == live.dropFirst())
    #elseif os(Linux)
    #expect(stored[0] == "linux")
    #endif
    let device = live[0] == "17" ? "18" : "17"
    return device + ":" + stored.dropFirst().joined(separator: ":")
}

@Test func safetyCopyPrecedesTheFirstRewriteAndSurvivesTheRemainingOnes() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let first = try package("A", in: root)
        let second = try package("B", in: root)
        let a = try library.open(first, bookmark: Data([0, 1, 2]))
        let b = try library.open(second, bookmark: Data([255]))
        #expect(try library.backUpLegacyCatalog(in: root) == nil)
        let raw = try Database(path: path)
        for (project, url) in [(a, first), (b, second)] {
            try raw.run("UPDATE projects SET directory_id = ? WHERE id = ?", previousMount(project, at: url), project.id)
        }
        let old = try library.snapshot()
        let file = try #require(try library.backUpLegacyCatalog(in: root))
        let bytes = try Data(contentsOf: file)
        #expect(try ProjectLibrary(path: file.path).snapshot() == old)
        _ = try library.reopen(old.projects[0], granted: first)
        #expect(try library.backUpLegacyCatalog(in: root) == file)
        _ = try library.reopen(old.projects[1], granted: second)
        #expect(try library.backUpLegacyCatalog(in: root) == nil)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try ProjectLibrary(path: file.path).snapshot() == old)
        #expect(try library.snapshot().projects == [a, b])
    }
}

@Test func unusableCatalogBackupDoesNotChangeTheOriginalOrTheConflictingFile() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let folder = try package("Reader", in: root)
        let entry = try library.open(folder)
        try Database(path: path).run("UPDATE projects SET directory_id = ?", previousMount(entry, at: folder))
        let before = try library.snapshot()
        let occupied = root.appendingPathComponent("Before folder ID update.sqlite")
        let data = Data("unrelated file".utf8)
        try data.write(to: occupied)
        #expect(throws: (any Error).self) { try library.backUpLegacyCatalog(in: root) }
        #expect(try library.snapshot() == before)
        #expect(try Data(contentsOf: occupied) == data)
    }
}

private func fixtureBookmark(for folder: URL) throws -> Data {
    #if os(macOS)
    return try folder.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    #else
    // Other hosts grant this fixture direct access. Exercise opaque bytes
    // through SQLite while keeping real bookmark resolution on macOS.
    return Data(folder.path.utf8)
    #endif
}

private func withFixtureGrant(_ project: ProjectLibrary.Project, _ body: (URL) throws -> Void) throws {
    let bookmark = try #require(project.bookmark)
    #if os(macOS)
    var stale = false
    let granted = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
    try #require(!stale)
    let scoped = granted.startAccessingSecurityScopedResource()
    defer { if scoped { granted.stopAccessingSecurityScopedResource() } }
    #else
    let granted = try #require(project.directory)
    #expect(bookmark == Data(granted.path.utf8))
    #endif
    try #require(granted.resolvingSymlinksInPath().path.utf8.elementsEqual(project.path.utf8))
    try body(granted)
}

@Test func aBuildSixCatalogCopyReopensThroughItsBookmarksAfterRemount() throws {
    try fixture { root, path in
        let files = FileManager.default
        let backup = root.appendingPathComponent("Build6.sqlite")
        let names = ["Zebra", "Reader #50%", "Atlas"]
        let manifest = """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(name: "Books", products: [.executable(name: "Reader", targets: ["App"])],
            targets: [.executableTarget(name: "App", path: ".")])
        """
        let modern: ProjectLibrary.Snapshot
        let legacy: ProjectLibrary.Snapshot
        do {
            let seed = try ProjectLibrary(path: backup.path)
            for name in names {
                let folder = try package(name, in: root)
                try Data(manifest.utf8).write(to: folder.appendingPathComponent("Package.swift"))
                try Data("let title = 1".utf8).write(to: folder.appendingPathComponent("Main.swift"))
                let row = try seed.open(folder, bookmark: fixtureBookmark(for: folder), select: name == names[1])
                try seed.remember(row, executable: "Reader", product: "Reader", source: "Main.swift")
            }
            modern = try seed.snapshot()
            let raw = try Database(path: backup.path)
            for row in modern.projects {
                let directory = try #require(row.directory)
                let key = try previousMount(row, at: directory)
                try #require(try raw.run("UPDATE projects SET directory_id = ? WHERE id = ?", key, row.id) == 1)
            }
            raw.close()
            legacy = try seed.snapshot()
        }
        try #require(legacy.projects.map(\.name) == names)
        try #require(legacy.selected?.name == names[1])
        for (before, after) in zip(legacy.projects, modern.projects) {
            try #require(before.directoryIdentity != after.directoryIdentity)
        }
        let original = try Data(contentsOf: backup)
        try files.copyItem(at: backup, to: URL(fileURLWithPath: path))
        let catalog = try ProjectLibrary(path: path)
        #expect(try catalog.snapshot() == legacy)

        // Migrate in a different order than the sidebar. Each verified row
        // may change only its identity, including across a catalog restart.
        var expected = legacy.projects
        for index in [1, 2, 0] {
            let row = legacy.projects[index]
            try withFixtureGrant(row) { granted in
                let folder = try ProjectLibrary.checkedFolder(for: row, granted: granted)
                let opened = try catalog.reopen(row, granted: folder)
                let product = try #require(row.product)
                let source = try #require(row.source)
                #expect(opened.paths(forProduct: product) == ["Package.swift", source])
                #expect(try opened.open(source).original == Data("let title = 1".utf8))
            }
            expected[index] = modern.projects[index]
            let snapshot = try ProjectLibrary(path: path).snapshot()
            #expect(snapshot == ProjectLibrary.Snapshot(projects: expected, selection: legacy.selection))
        }
        #expect(try catalog.snapshot() == modern)

        let selected = try #require(modern.selected)
        let fields = try #require(selected.directoryIdentity).split(separator: ":").map(String.init)
        let raw = try Database(path: path)
        for index in fields.indices {
            var wrong = fields
            wrong[index] = index == 0 ? UUID().uuidString : (fields[index] == "1" ? "2" : "1")
            try raw.run("UPDATE projects SET directory_id = ? WHERE id = ?", wrong.joined(separator: ":"), selected.id)
            let changed = try #require(try catalog.snapshot().selected)
            try withFixtureGrant(changed) { granted in
                #expect(throws: ProjectLibrary.Failure.changedFolder) { try catalog.reopen(changed, granted: granted) }
            }
            #expect(try catalog.snapshot().selected == changed)
        }
        try raw.run("UPDATE projects SET directory_id = ? WHERE id = ?", selected.directoryIdentity, selected.id)
        raw.close()

        // A real replacement at the exact same path needs a fresh choice.
        let folder = try #require(selected.directory)
        let moved = root.appendingPathComponent("Moved")
        try files.moveItem(at: folder, to: moved)
        try files.copyItem(at: moved, to: folder)
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try catalog.reopen(selected, granted: folder) }
        let fresh = try catalog.relink(selected, to: folder, bookmark: fixtureBookmark(for: folder))
        #expect(fresh.directoryIdentity != selected.directoryIdentity)
        #expect(fresh.id == selected.id && fresh.revision > selected.revision)
        #expect(fresh.source == selected.source && fresh.product == selected.product && fresh.executable == selected.executable)
        let restarted = try ProjectLibrary(path: path)
        let snapshot = try restarted.snapshot()
        #expect(snapshot.projects.map(\.id) == modern.projects.map(\.id))
        #expect(snapshot.selected == fresh)
        try withFixtureGrant(fresh) { granted in
            let reopened = try restarted.reopen(fresh, granted: granted)
            #expect(reopened.paths == ["Package.swift", "Main.swift"])
        }
        #expect(try Data(contentsOf: backup) == original)
    }
}

@Test func verifiedReopenMigratesBuildSixWithoutRenewingTheGrantOrInvalidatingTheEditor() throws {
    try fixture { root, path in
        let folder = try package("Reader", in: root)
        let library = try ProjectLibrary(path: path)
        let entry = try library.open(folder, name: "My Reader", bookmark: Data([0, 8, 255]))
        let saved = try library.remember(entry, executable: "Reader", product: "Models", source: "Sources/Book.swift")
        let raw = try Database(path: path)
        let legacy = try previousMount(saved, at: folder)
        try raw.run("UPDATE projects SET directory_id = ?", legacy)
        let restarted = try ProjectLibrary(path: path)
        let old = try #require(try restarted.snapshot().selected)
        #expect(old.directoryIdentity == legacy)
        #expect(try ProjectLibrary.checkedFolder(for: old, granted: folder).path == folder.path)
        try raw.execute("""
            CREATE TRIGGER skip_upgrade BEFORE UPDATE OF directory_id ON projects
            BEGIN SELECT RAISE(IGNORE); END;
            """)
        #expect(throws: ProjectLibrary.Failure.corrupt) { try restarted.reopen(old, granted: folder) }
        #expect(try restarted.snapshot().selected == old)
        try raw.execute("DROP TRIGGER skip_upgrade")
        #expect(try restarted.reopen(old, granted: folder).paths == ["Package.swift"])
        #expect(try ProjectLibrary(path: path).snapshot().selected == saved)
        #expect(try library.reopen(old, granted: folder).paths == ["Package.swift"])
        let edited = try library.remember(old, executable: "Reader", product: "App", source: "Main.swift")
        #expect(edited.revision == old.revision + 1)
        #expect(edited.directoryIdentity == saved.directoryIdentity && edited.bookmark == saved.bookmark)
        #expect(throws: ProjectLibrary.Failure.conflict) { try restarted.reopen(old, granted: folder) }
        #expect(throws: ProjectLibrary.Failure.conflict) { try restarted.remove(old) }
        #expect(throws: ProjectLibrary.Failure.conflict) {
            try restarted.remember(old, executable: nil, product: nil, source: nil)
        }
    }
}

@Test func oldMountNumbersDoNotDuplicateMovedPackagesOrDiscardUnchangedBookmarks() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let folder = try package("Reader", in: root)
        let moved = root.appendingPathComponent("Moved")
        let saved = try library.open(folder, bookmark: Data([1]))
        let raw = try Database(path: path)
        let legacy = try previousMount(saved, at: folder)
        try raw.run("UPDATE projects SET directory_id = ?", legacy)
        let old = try #require(try library.snapshot().selected)
        try FileManager.default.moveItem(at: folder, to: moved)
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try library.reopen(old, granted: moved) }
        #expect(throws: ProjectLibrary.Failure.duplicate) { try library.open(moved) }
        #expect(try library.snapshot().projects == [old])
        try FileManager.default.moveItem(at: moved, to: folder)
        #expect(try library.open(folder) == saved)
        try raw.run("UPDATE projects SET directory_id = ?", legacy)
        #expect(try library.relink(old, to: folder) == saved)
        let renewed = try library.open(folder, bookmark: Data([2]))
        #expect(renewed.revision == saved.revision + 1)
        #expect(throws: ProjectLibrary.Failure.conflict) { try library.reopen(old, granted: folder) }
        #expect(throws: ProjectLibrary.Failure.conflict) { try library.relink(old, to: folder) }
    }
}

@Test func aDifferentInodeBirthTimeOrVolumeCannotInheritAStoredGrant() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let folder = try package("Reader", in: root)
        let saved = try library.open(folder, bookmark: Data([1]))
        let raw = try Database(path: path)
        let legacy = try previousMount(saved, at: folder).split(separator: ":").map(String.init)
        for index in legacy.indices {
            var changed = legacy
            changed[index] = index == 0 ? UUID().uuidString : (legacy[index] == "1" ? "2" : "1")
            try raw.run("UPDATE projects SET directory_id = ?", changed.joined(separator: ":"))
            let wrong = try #require(try library.snapshot().selected)
            #expect(throws: ProjectLibrary.Failure.changedFolder) { try ProjectLibrary.checkedFolder(for: wrong) }
            #expect(throws: ProjectLibrary.Failure.changedFolder) { try library.reopen(wrong, granted: folder) }
            #expect(throws: ProjectLibrary.Failure.changedFolder) { try library.open(folder) }
            #expect(throws: ProjectLibrary.Failure.conflict) { try library.remove(saved) }
            #expect(try library.snapshot().selected == wrong)
        }
    }
}

@Test func reopeningTheSameFolderFocusesOneRowWithItsLastEditorSelection() throws {
    try fixture { root, path in
        let files = FileManager.default
        let folder = try package("A/Reader's Desk", in: root)
        let other = try package("B/Reader's Desk", in: root)
        let alias = root.appendingPathComponent("Alias")
        try files.createSymbolicLink(at: alias, withDestinationURL: folder)
        let bookmark = Data([0, 255, 12, 0])
        let saved: ProjectLibrary.Snapshot
        do {
            let library = try ProjectLibrary(path: path)
            let first = try library.open(folder, bookmark: bookmark)
            let latest = try library.remember(first, executable: "Reader", product: "Common", source: "Sources/Common/Book.swift")
            let second = try library.open(other)
            #expect(try library.snapshot().selected == second)
            #expect(try library.open(alias) == latest)
            #expect(try library.open(folder) == latest)
            saved = try library.snapshot()
            #expect(saved.projects == [latest, second])
            #expect(saved.selection == first.id)
        }
        let reopened = try ProjectLibrary(path: path)
        let snapshot = try reopened.snapshot()
        #expect(snapshot == saved)
        let picked = try #require(snapshot.selected)
        #expect(picked.bookmark == bookmark)
        #expect(picked.name == "Reader's Desk")
        #expect(picked.executable == "Reader")
        #expect(picked.product == "Common")
        #expect(picked.source == "Sources/Common/Book.swift")
        #expect(try ProjectLibrary.checkedFolder(for: picked).path == folder.path)
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["Package.swift"])
    }
}

@Test func forgettingAProjectCannotWriteOrRemoveItsFiles() throws {
    try fixture { root, path in
        let files = FileManager.default
        let folder = try package("App", in: root)
        let source = folder.appendingPathComponent("App.swift")
        let personal = Data("// A private source that stays in its own checkout".utf8)
        try personal.write(to: source)
        let library = try ProjectLibrary(path: path)
        let bookmark = Data(UUID().uuidString.utf8)
        let opened = try library.open(folder, bookmark: bookmark, select: false)
        #expect(try library.snapshot().selection == nil)
        let catalog = URL(fileURLWithPath: path)
        #expect(try Data(contentsOf: catalog).range(of: personal) == nil)
        #expect(try Data(contentsOf: catalog).range(of: bookmark) != nil)
        try library.remove(opened)
        #expect(try Data(contentsOf: catalog).range(of: bookmark) == nil)
        #expect(try ProjectLibrary(path: path).snapshot() == ProjectLibrary.Snapshot())
        #expect(try Data(contentsOf: source) == personal)
        #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["App.swift", "Package.swift"])
        #expect(try library.open(folder).id != opened.id)
    }
}

@Test func movedFoldersKeepTheirIDAndDiscardTheOldBookmark() throws {
    try fixture { root, path in
        let files = FileManager.default
        let library = try ProjectLibrary(path: path)
        let folder = try package("Original", in: root)
        let destination = root.appendingPathComponent("Moved")
        let opened = try library.open(folder, bookmark: Data([1]))
        let edited = try library.remember(opened, executable: "App", product: "App", source: "App.swift")
        try files.moveItem(at: folder, to: destination)
        #expect(throws: (any Error).self) { try ProjectLibrary.checkedFolder(for: edited) }
        #expect(try ProjectLibrary(path: path).snapshot().selected == edited)
        let moved = try library.relink(edited, to: destination)
        #expect(moved.id == opened.id)
        #expect(moved.path == destination.path)
        #expect(moved.name == "Moved")
        #expect(moved.source == "App.swift")
        #expect(moved.bookmark == nil)
        let refreshed = try library.open(destination, bookmark: Data([2]))
        #expect(refreshed.id == opened.id)
        #expect(refreshed.bookmark == Data([2]))
        #expect(try library.snapshot().projects == [refreshed])
        try files.removeItem(at: destination)
        try library.remove(refreshed)
        #expect(try library.snapshot().projects.isEmpty)
    }
}

@Test func nativeAliasesAndSpellingStayDistinctFromSimilarFolders() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let folder = try package("What? 50% #1", in: root)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let first = try library.open(alias)
        #expect(first.path.utf8.elementsEqual(folder.path.utf8))
        #expect(try library.open(folder.appendingPathComponent(".")) == first)
        #expect(try library.open(URL(fileURLWithPath: folder.path + "/")) == first)
        let remote = folder.absoluteString.replacingOccurrences(of: "file:///", with: "file://elsewhere/")
        for value in [remote, folder.absoluteString + "?query", folder.absoluteString + "#fragment"] {
            let invalid = try #require(URL(string: value))
            #expect(throws: ProjectLibrary.Failure.invalidPath) { try library.open(invalid) }
        }
        let damaged = try package("Damaged", in: root)
        try Data([255]).write(to: damaged.appendingPathComponent("Package.swift"))
        #expect(throws: ProjectError.invalidText) { try library.open(damaged) }
        #expect(throws: ProjectLibrary.Failure.notPackage) { try library.open(folder.appendingPathComponent("Package.swift")) }
        #expect(try library.snapshot().projects == [first])

        #if os(Linux)
        let composed = try library.open(package("Café", in: root))
        let decomposed = try library.open(package("Cafe\u{301}", in: root))
        #expect(composed.id != decomposed.id)
        #expect(!composed.path.utf8.elementsEqual(decomposed.path.utf8))
        #expect(try library.open(folder) == first)
        #endif
    }
}

@Test func aNewCheckoutAtTheSamePathNeedsAnExplicitRelinkAndItsOwnGrant() throws {
    try fixture { root, path in
        let files = FileManager.default
        let library = try ProjectLibrary(path: path)
        let folder = try package("Reader", in: root)
        let moved = root.appendingPathComponent("Moved")
        let old = try library.open(folder, bookmark: Data([1]))
        let saved = try library.remember(old, executable: "Reader", product: "Reader", source: "Main.swift")
        let other = try library.open(package("Other", in: root))
        try files.moveItem(at: folder, to: moved)
        try files.copyItem(at: moved, to: folder)
        let reopened = try ProjectLibrary(path: path)
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try ProjectLibrary.checkedFolder(for: saved) }
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try reopened.open(folder, bookmark: Data([2])) }
        #expect(throws: ProjectLibrary.Failure.duplicate) { try reopened.open(moved) }
        #expect(try reopened.snapshot() == ProjectLibrary.Snapshot(projects: [saved, other], selection: other.id))
        let replacement = try reopened.relink(saved, to: folder)
        #expect(replacement.bookmark == nil && replacement.id == saved.id)
        #expect(replacement.directoryIdentity != saved.directoryIdentity)
        #expect(throws: ProjectLibrary.Failure.conflict) { try library.remove(saved) }
        #expect(try library.open(folder, bookmark: Data([3])).bookmark == Data([3]))
        #expect(try library.open(moved).id != saved.id)
    }
}

@Test func upgradingVersionOneKeepsRowsWithoutTrustingTheirPaths() throws {
    try fixture { root, path in
        let folder = try package("App", in: root)
        let db = try Database(path: path)
        try db.execute("""
            CREATE TABLE projects (
                position INTEGER PRIMARY KEY, id TEXT UNIQUE, name TEXT, path TEXT,
                virtual INTEGER, bookmark BLOB, executable TEXT, product TEXT, source TEXT,
                revision INTEGER DEFAULT 1, UNIQUE(virtual, path)
            );
            CREATE TABLE library_state (singleton INTEGER PRIMARY KEY, selection TEXT);
            INSERT INTO library_state VALUES (1, 'Old');
            PRAGMA application_id = 0x53484B52;
            PRAGMA user_version = 1;
            """)
        try db.run("""
            INSERT INTO projects (id, name, path, virtual, bookmark, source)
            VALUES ('Old', 'My app', ?, 0, X'0102', 'Main.swift')
            """, folder.path)
        let disk = try ProjectLibrary(path: path)
        let before = try disk.snapshot()
        let old = try #require(before.selected)
        #expect(old.id == "Old" && old.directoryIdentity == nil)
        #expect(old.source == "Main.swift" && old.bookmark == Data([1, 2]))
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try ProjectLibrary.checkedFolder(for: old) }
        let renewed = try disk.open(folder)
        #expect(renewed.id == old.id && renewed.name == old.name && renewed.source == old.source)
        #expect(renewed.bookmark == nil && renewed.revision > old.revision)
        #expect(try ProjectLibrary.checkedFolder(for: renewed).path == folder.path)
        #expect(try ProjectLibrary(path: path).snapshot().projects == [renewed])
    }
}

@Test func symlinkReplacementsAndRelinksOntoOtherProjectsAreRefused() throws {
    try fixture { root, path in
        let files = FileManager.default
        let library = try ProjectLibrary(path: path)
        let folder = try package("First", in: root)
        let other = try package("Second", in: root)
        let project = try library.open(folder)
        let neighbor = try library.open(other)
        let before = try library.snapshot()
        #expect(throws: ProjectLibrary.Failure.duplicate) { try library.relink(project, to: other) }
        try files.removeItem(at: folder)
        try files.createSymbolicLink(at: folder, withDestinationURL: other)
        #expect(throws: ProjectLibrary.Failure.changedFolder) { try ProjectLibrary.checkedFolder(for: project) }
        try files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: folder.appendingPathComponent("Package.swift"),
                                     withDestinationURL: other.appendingPathComponent("Package.swift"))
        #expect(throws: ProjectLibrary.Failure.notPackage) { try library.open(folder) }
        #expect(throws: ProjectLibrary.Failure.notPackage) { try library.relink(neighbor, to: folder) }
        #expect(try library.snapshot() == before)
    }
}

@Test func removingTheSelectedRowPicksANeighborWithoutReordering() throws {
    try fixture { root, _ in
        let library = try ProjectLibrary()
        let first = try library.open(package("one", in: root))
        let middle = try library.open(package("two", in: root))
        let last = try library.open(package("three", in: root))
        try library.select(middle.id)
        try library.remove(middle)
        #expect(try library.snapshot() == ProjectLibrary.Snapshot(projects: [first, last], selection: last.id))
        try library.remove(last)
        #expect(try library.snapshot().selection == first.id)
        try library.select(nil)
        #expect(throws: ProjectLibrary.Failure.missing) { try library.select(middle.id) }
        #expect(try library.snapshot().selection == nil)
        try library.remove(first)
        #expect(try library.snapshot() == ProjectLibrary.Snapshot())
    }
}

@Test func sourceHintsMustStayInsideThePackage() throws {
    try fixture { root, _ in
        let library = try ProjectLibrary()
        let project = try library.open(package("folder/project", in: root))
        for outside in ["..", "a/../other", "./secret", "/absolute", "C:\\private", "folder//game", "bad\0value",
                        "../\u{301}outside", "/\u{301}absolute"] {
            #expect(throws: ProjectLibrary.Failure.invalidPath) {
                try library.remember(project, executable: nil, product: nil, source: outside)
            }
        }
        #expect(try library.snapshot().projects == [project])
    }
}

@Test func twoWindowsCannotOverwriteOrRemoveANewerSelection() throws {
    try fixture { root, path in
        let first = try ProjectLibrary(path: path)
        let second = try ProjectLibrary(path: path)
        let folder = try package("Reader", in: root)
        let stale = try first.open(folder)
        let newer = try second.remember(stale, executable: "Reader", product: "Tools", source: "Tools/View.swift")
        #expect(newer.revision > stale.revision)
        #expect(try first.remember(newer, executable: "Reader", product: "Tools", source: "Tools/View.swift") == newer)
        #expect(throws: ProjectLibrary.Failure.conflict) {
            try first.remember(stale, executable: "Other", product: nil, source: "Other.swift")
        }
        #expect(throws: ProjectLibrary.Failure.conflict) { try first.remove(stale) }
        #expect(throws: ProjectLibrary.Failure.conflict) { try first.relink(stale, to: folder, bookmark: Data([2])) }
        #expect(try first.snapshot().projects == [newer])
        try second.remove(newer)
        #expect(throws: ProjectLibrary.Failure.missing) { try first.remove(newer) }
        #expect(try first.snapshot().projects.isEmpty)
    }
}

@Test func openingConcurrentlyDoesNotDuplicateTheProject() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }
    let folder = try package("Counter", in: root)
    let library = try ProjectLibrary()
    var ids = Set<String>()
    try await withThrowingTaskGroup(of: String.self) { tasks in
        for _ in 0..<12 {
            tasks.addTask { try library.open(folder).id }
        }
        for try await id in tasks { ids.insert(id) }
    }
    #expect(ids.count == 1)
    let snapshot = try library.snapshot()
    #expect(snapshot.projects.count == 1)
    #expect(snapshot.selection == ids.first)
}

@Test func readOnlyPackagesNeedNoWriteAccess() throws {
    try fixture { root, path in
        let files = FileManager.default
        let folder = try package("Read only", in: root)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let library = try ProjectLibrary(path: path)
        let entry = try library.open(folder, bookmark: Data())
        #expect(try library.snapshot().selected?.bookmark == Data())
        try library.remove(entry)
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["Package.swift"])
        #expect(try files.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber == 0o555)
    }
}

@Test func lockedDatabaseAndRejectedSelectionLeaveNoPartialRows() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let selected = try library.open(package("before", in: root))
        let before = try library.snapshot()
        let other = try Database(path: path)
        try other.transaction(.immediate) { _ in
            do {
                try library.open(package("busy", in: root))
                Issue.record("A competing writer should have been refused")
            } catch let error as SQLiteError { #expect(error.isBusy) }
        }
        #expect(try library.snapshot() == before)
        // A real SQLite abort after the INSERT must undo the whole change.
        try other.execute("""
            CREATE TRIGGER deny_focus BEFORE UPDATE ON library_state
            BEGIN SELECT RAISE(ABORT, 'write denied'); END;
            """)
        #expect(throws: SQLiteError.self) { try library.open(package("failed", in: root)) }
        #expect(throws: SQLiteError.self) { try library.remove(selected) }
        #expect(try library.snapshot() == before)
        try other.execute("DROP TRIGGER deny_focus")
        let retry = try library.open(package("failed", in: root))
        #expect(try library.snapshot().projects == [selected, retry])
    }
}

@Test func incompatibleAndCorruptLibrariesAreNeverReset() throws {
    try fixture { root, path in
        let other = try Database(path: path)
        try other.execute("CREATE TABLE notes(value TEXT); INSERT INTO notes VALUES ('important')")
        #expect(throws: ProjectLibrary.Failure.incompatibleDatabase) { try ProjectLibrary(path: path) }
        #expect(try other.query("SELECT value FROM notes") { $0.text(0) } == ["important"])

        let fresh = root.appendingPathComponent("Fresh.sqlite").path
        let library = try ProjectLibrary(path: fresh)
        let entry = try library.open(package("Samples", in: root))
        let raw = try Database(path: fresh)
        try raw.execute("PRAGMA user_version = 999")
        #expect(throws: ProjectLibrary.Failure.incompatibleDatabase) { try ProjectLibrary(path: fresh) }
        #expect(try raw.query("SELECT id FROM projects") { $0.text(0) } == [entry.id])
        try raw.execute("PRAGMA user_version = 2; UPDATE projects SET source = '../outside.swift'")
        #expect(throws: ProjectLibrary.Failure.corrupt) { try library.snapshot() }
        #expect(throws: ProjectLibrary.Failure.corrupt) { try ProjectLibrary(path: fresh) }
        #expect(try raw.query("SELECT source FROM projects") { $0.text(0) } == ["../outside.swift"])

        let damaged = root.appendingPathComponent("Damaged.sqlite")
        let bytes = Data("not a database".utf8)
        try bytes.write(to: damaged)
        #expect(throws: (any Error).self) { try ProjectLibrary(path: damaged.path) }
        #expect(try Data(contentsOf: damaged) == bytes)
    }
}

@Test func skippedDatabaseWritesDoNotLookLikeSuccessfulEdits() throws {
    try fixture { root, path in
        let library = try ProjectLibrary(path: path)
        let project = try library.open(package("first", in: root))
        let before = try library.snapshot()
        let db = try Database(path: path)
        try db.execute("""
            CREATE TRIGGER stop_update BEFORE UPDATE ON projects BEGIN SELECT RAISE(IGNORE); END;
            CREATE TRIGGER stop_delete BEFORE DELETE ON projects BEGIN SELECT RAISE(IGNORE); END;
            """)
        #expect(throws: ProjectLibrary.Failure.corrupt) {
            try library.remember(project, executable: "Reader", product: nil, source: nil)
        }
        #expect(throws: ProjectLibrary.Failure.corrupt) { try library.remove(project) }
        #expect(try library.snapshot() == before)
    }
}
