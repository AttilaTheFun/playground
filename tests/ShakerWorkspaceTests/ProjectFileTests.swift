import Foundation
import ShakerWorkspace
import Testing

private func fixture(_ test: (URL, URL) throws -> Void) throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Games/Ski")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    try Data("start".utf8).write(to: folder.appendingPathComponent("Main.swift"))
    try test(root.resolvingSymlinksInPath(), folder.resolvingSymlinksInPath())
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
