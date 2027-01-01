import Foundation
import ShakerWorkspace
import Testing

@Test func installedStudioContentCanBeEditedAlongsideItsSavedContext() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }
    let zip = try Data(contentsOf: URL(fileURLWithPath: "shared/app/Examples.zip"))
    let examples = try #require(try ProjectBundle.installOnce(in: root) { zip })
    let folder = try #require(try SwiftPackageFolder(opening: examples, includingResources: true))
    let content = try ProjectContent.read(folder)
    #expect(content.configuration.navigator == .content)
    let item = try #require(content.documents.first { $0.primary.name == "Living Room" }?.primary)
    let model = try #require(try content.studioWithContext(item, in: folder))
    let context = try #require(model.companion)
    #expect(!context.instances.isEmpty)
    let source = try #require(content.sources[item.path])
    let edit = try model.setting("height", to: 0.21)
    let edited = try edit.replacing(in: source)
    #expect(edited != source)
    #expect(edited == source.replacingOccurrences(of: "Vase(height: 0.17,", with: "Vase(height: 0.21,"))
    #expect(edit.companion == context)
}

@Test func installsExamplesOnceAndPreservesAllLocalPackages() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: root) }

    let zip = try Data(contentsOf: URL(fileURLWithPath: "shared/app/Examples.zip"))
    let examples = try #require(try ProjectBundle.installOnce(in: root) { zip })
    let folder = try #require(try SwiftPackageFolder(opening: examples))
    #expect(folder.summary?.executables.count == 11)
    let game = examples.appendingPathComponent("Sources/Game2048/Game2048.swift")
    let edit = try Data(contentsOf: game) + Data("\n// Saved changes\n".utf8)
    try edit.write(to: game)

    var library = LocalPackages(root: root)
    for kind in ProjectTemplate.allCases {
        let project = try library.create(named: kind.rawValue, from: kind)
        let opened = try #require(try SwiftPackageFolder(opening: project))
        #expect(opened.paths.contains("Editor.swift"))
        #expect(opened.summary?.name == kind.rawValue)
        #expect(throws: (any Error).self) { try library.create(named: kind.rawValue, from: kind) }
    }
    #expect(throws: (any Error).self) { try library.create(named: "../escaped", from: .console) }
    let link = examples.deletingLastPathComponent().appendingPathComponent("link.shaker")
    try files.createSymbolicLink(at: link, withDestinationURL: examples)
    var reopened = LocalPackages(root: root)
    reopened.refresh()
    #expect(reopened.problem == nil)
    #expect(reopened.projects.count == ProjectTemplate.allCases.count)
    #expect(reopened.projects == library.projects)
    let previous = try ProjectBundle.installOnce(in: root) {
        Issue.record("Relaunch read the bundled ZIP again")
        return zip
    }
    #expect(previous == examples)
    #expect(try Data(contentsOf: game) == edit)
}
