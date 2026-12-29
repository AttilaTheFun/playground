import Foundation
import XCTest

final class MigrationTests: XCTestCase {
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
