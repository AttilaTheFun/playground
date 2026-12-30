import Foundation
import XCTest

final class MigrationTests: XCTestCase {
    #if os(macOS) || os(Linux)
    func testOriginalLibraryAndStudioAreKeptExactlyOnce() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let entries = ["shaker/projects.json", "shaker/First/App.swift", "shaker/Second/transcript", "Shaker Studio/Scene.shaker"]
        for entry in entries + ["shaker/runs/temporary", "playground/old"] {
            let file = root.appendingPathComponent(entry)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(entry.utf8).write(to: file)
        }
        let backup = try XCTUnwrap(ProjectBackup.prepare(in: root))
        try Data("changed".utf8).write(to: root.appendingPathComponent(entries[1]))
        XCTAssertEqual(try ProjectBackup.prepare(in: root), backup)
        for entry in entries {
            XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent(entry)), Data(entry.utf8))
        }
        XCTAssertFalse(fm.fileExists(atPath: backup.appendingPathComponent("shaker/runs").path))
        XCTAssertFalse(fm.fileExists(atPath: backup.appendingPathComponent("playground").path))
    }

    func testEmptyInstallAndIncompleteBackup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        XCTAssertNil(try ProjectBackup.prepare(in: root))
        try fm.createDirectory(at: root.appendingPathComponent("shaker"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: root.appendingPathComponent("shaker/projects.json"))
        XCTAssertNil(try ProjectBackup.prepare(in: root))
        let file = root.appendingPathComponent("Shaker Backups/Before 0.73.0/.complete")
        try Data("incomplete".utf8).write(to: file)
        XCTAssertThrowsError(try ProjectBackup.prepare(in: root))
        XCTAssertEqual(try Data(contentsOf: file), Data("incomplete".utf8))
    }

    func testRefuseRedirectedLibraryAndRetry() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("playground")
        let live = root.appendingPathComponent("shaker")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appendingPathComponent("projects.json"))
        try fm.createSymbolicLink(at: live, withDestinationURL: old)
        XCTAssertThrowsError(try ProjectBackup.prepare(in: root))
        try fm.removeItem(at: live)
        let copy = try XCTUnwrap(ProjectBackup.prepare(in: root))
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("playground/projects.json")), Data("old".utf8))
    }
    #endif

    func testMissingIndexDoesNotCreateALibrary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("playground")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        let settings = old.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: settings)
        try ProjectMigration.copyIfNeeded(in: root)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("shaker").path))
        XCTAssertTrue(fm.fileExists(atPath: settings.path))
    }

    func testCopyKeepsProjectsWithMissingSource() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("playground")
        let new = root.appendingPathComponent("shaker")
        for id in ["A", "B"] {
            try fm.createDirectory(at: old.appendingPathComponent(id), withIntermediateDirectories: true)
        }
        let index = Data(#"{"projects":[{"id":"A","name":"Notes"},{"id":"B","name":"Edited"}]}"#.utf8)
        let chat = Data("[]".utf8)
        let source = Data("print(43)".utf8)
        try index.write(to: old.appendingPathComponent("projects.json"))
        try chat.write(to: old.appendingPathComponent("A/chat.json"))
        try source.write(to: old.appendingPathComponent("B/App.swift"))
        try ProjectMigration.copyIfNeeded(in: root)
        for library in [old, new] {
            XCTAssertFalse(fm.fileExists(atPath: library.appendingPathComponent("A/App.swift").path))
            XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("A/chat.json")), chat)
            XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("B/App.swift")), source)
            XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("projects.json")), index)
        }
    }

    func testStagedCopyAndRetry() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let old = root.appendingPathComponent("playground")
        let new = root.appendingPathComponent("shaker")
        try ProjectMigration.copyIfNeeded(in: root)
        XCTAssertFalse(manager.fileExists(atPath: new.path))
        try manager.createDirectory(at: old.appendingPathComponent("A"), withIntermediateDirectories: true)
        let index = Data(#"{"projects":[{"id":"A","name":"Edited"}],"selection":"A"}"#.utf8)
        try index.write(to: old.appendingPathComponent("projects.json"))
        let draft = Data("print(42)".utf8)
        let chat = Data("[]".utf8)
        try chat.write(to: old.appendingPathComponent("A/chat.json"))
        try manager.createDirectory(at: root.appendingPathComponent(".shaker-interrupted"), withIntermediateDirectories: false)
        // A present but corrupt index must not create a partial library.
        try Data("broken".utf8).write(to: old.appendingPathComponent("projects.json"))
        XCTAssertThrowsError(try ProjectMigration.copyIfNeeded(in: root))
        XCTAssertFalse(manager.fileExists(atPath: new.path))
        try index.write(to: old.appendingPathComponent("projects.json"))
        try draft.write(to: old.appendingPathComponent("A/App.swift"))
        try ProjectMigration.copyIfNeeded(in: root)
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("projects.json")), index)
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("A/chat.json")), chat)
        let source = new.appendingPathComponent("A/App.swift")
        XCTAssertEqual(try Data(contentsOf: source), draft)
        let changes = Data("print(43)".utf8)
        try changes.write(to: source)
        try ProjectMigration.copyIfNeeded(in: root)
        XCTAssertEqual(try Data(contentsOf: source), changes)
        XCTAssertEqual(try Data(contentsOf: old.appendingPathComponent("A/App.swift")), draft)
    }
}
