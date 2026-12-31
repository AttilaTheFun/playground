import Foundation
import Testing

private let mainApp = """
import SwiftUI
@main struct TinyApp: App {
    var body: some Scene { WindowGroup { Text("Swift") } }
}
"""

@MainActor
private func withFolder(_ test: (URL) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try await test(root)
}

@MainActor @Test func folderImportKeepsPathsAndRestoresTheSelectedLocalFile() async throws {
    try await withFolder { root in
        let contents = ["// manifest", mainApp, "// helper", "// ignored", "// ignored", "// ignored"]
        let paths = ["Demo/Package.swift", "Demo/Sources/App/App.swift", "Demo/Tests/App.swift",
                     "Demo/.build/junk.swift", "Demo/DerivedData/Ignore.swift", "Demo/Notes.txt"]
        let selection = try BrowserSelection(paths.enumerated().map { i, path in
            BrowserSelection.Entry(path: path, size: contents[i].utf8.count)
        })
        #expect(selection.title == "Demo")
        var read: [Int] = []
        let folder = try await BrowserFolder.copy(selection, in: root) { index in
            read.append(index)
            return Data(contents[index].utf8)
        }
        #expect(Set(read) == [0, 1, 2])
        #expect(folder.items.map(\.name) == ["Package.swift", "Sources", "Tests"])
        let first = try #require(folder.items[1].children?.first?.children?.first)
        let second = try #require(folder.items[2].children?.first)
        #expect(first.name == second.name)
        #expect(first.id != second.id)
        #expect(folder.path == "Package.swift")
        let a = try #require(first.slot)
        let b = try #require(second.slot)
        #expect(folder.select(a))
        #expect(folder.application == "import Isomer\n" + mainApp)
        #expect(folder.text == mainApp)
        let changed = "import Isomer\n" + mainApp + "\n// first edit 🛰️"
        folder.edit(changed, slot: a)
        #expect(folder.application == changed)
        #expect(folder.select(b))
        folder.edit("stale", slot: a)
        #expect(folder.text == "// helper")
        #expect(folder.application == nil)
        folder.edit("// test edit", slot: b)
        let reopened = try #require(BrowserFolder.restore(id: folder.id, in: root))
        #expect(reopened.path == "Tests/App.swift")
        #expect(reopened.select(reopened.selected))
        #expect(reopened.text == "// test edit")
        #expect(reopened.select(a))
        #expect(reopened.text == changed)
        let other = try await BrowserFolder.copy(selection, in: root) { Data(contents[$0].utf8) }
        #expect(other.id != folder.id)
        #expect(other.select(a))
        #expect(other.text == mainApp)
    }
}

@MainActor @Test func aManifestIsNeverARunnableFile() async throws {
    try await withFolder { root in
        let paths = ["Demo/Package.swift", "Demo/Sibling/Package@swift-6.0.swift", "Demo/Sibling/Package.swift"]
        let selection = try BrowserSelection(paths.map { .init(path: $0, size: mainApp.utf8.count) })
        let folder = try await BrowserFolder.copy(selection, in: root) { _ in Data(mainApp.utf8) }
        for slot in selection.sources.indices {
            #expect(folder.select(slot))
            #expect(folder.text == mainApp)
            #expect(folder.application == nil)
        }
    }
}

@Test func malformedAndOversizedSelectionsFailBeforeReadingContents() throws {
    func entries(_ paths: [String]) -> [BrowserSelection.Entry] { paths.map { .init(path: $0, size: 1) } }
    for path in ["../App.swift", "Demo//App.swift", "/App.swift", "App.swift", "Demo/A\\B.swift", "Demo/../\u{301}A.swift"] {
        #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries([path])) }
    }
    #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries(["A/File.swift", "B/File.swift"])) }
    #expect(throws: BrowserSelection.Failure.invalid) { try BrowserSelection(entries(["A/é.swift", "A/e\u{301}.swift"])) }
    #expect(throws: BrowserSelection.Failure.empty) { try BrowserSelection(entries(["A/.build/Generated.swift"])) }
    #expect(throws: BrowserSelection.Failure.large) {
        try BrowserSelection([.init(path: "A/Big.swift", size: 16 * 1024 * 1024 + 1)])
    }
    #expect(throws: BrowserSelection.Failure.large) {
        try BrowserSelection(entries((0...2_048).map { "A/\($0).swift" }))
    }
}

@MainActor @Test func unreadableSourceLeavesNoPartialCopy() async throws {
    try await withFolder { root in
        let sources = ["Demo/A.swift", "Demo/B.swift"]
        let selection = try BrowserSelection(sources.map { .init(path: $0, size: 1) })
        for invalid in [Data(), Data([0xff]), Data([0])] {
            do {
                _ = try await BrowserFolder.copy(selection, in: root) { $0 == 0 ? Data("a".utf8) : invalid }
                Issue.record("A changed or non-text source must fail import")
            } catch BrowserSelection.Failure.encoding {}
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }
        #expect(BrowserFolder.restore(id: "folder-../x", in: root) == nil)
    }
}
