import Foundation
import XCTest

final class MigrationTests: XCTestCase {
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
        // A missing source must stop the copy before publishing the index.
        XCTAssertThrowsError(try ProjectMigration.copyIfNeeded(in: root))
        XCTAssertFalse(manager.fileExists(atPath: new.path))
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
