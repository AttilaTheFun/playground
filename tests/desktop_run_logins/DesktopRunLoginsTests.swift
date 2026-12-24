import Foundation
import XCTest

/// `DesktopRunLogins` keeps each project's run logins under its own keychain
/// namespace and removes the old shared "playground_run" store once. These
/// check the per-project namespaces and that the one-time removal is
/// crash-safe: it takes only the shared store, leaves every other keychain
/// and file alone, and a second run (or one after a crash) removes nothing
/// more.
final class DesktopRunLoginsTests: XCTestCase {
    var base = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("desktop-run-logins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: base) }

    private func makeKeychain(_ namespace: String, key: String = "token", value: String = "secret") throws {
        let directory = DesktopRunLogins.keychainDirectory(in: base, namespace: namespace)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try value.write(to: directory.appendingPathComponent(key), atomically: true, encoding: .utf8)
    }

    private func exists(_ namespace: String) -> Bool {
        FileManager.default.fileExists(atPath: DesktopRunLogins.keychainDirectory(in: base, namespace: namespace).path)
    }

    private var markerExists: Bool {
        FileManager.default.fileExists(atPath: base.appendingPathComponent(".playground-cleared-shared-run-logins").path)
    }

    // MARK: namespaces — one per project id

    func testEachProjectHasItsOwnNamespace() {
        let a = DesktopRunLogins.runKeychainNamespace(forProject: "11111111-A")
        let b = DesktopRunLogins.runKeychainNamespace(forProject: "22222222-B")
        XCTAssertEqual(a, "playground_run.11111111-A")
        XCTAssertEqual(b, "playground_run.22222222-B")
        XCTAssertNotEqual(a, b, "two projects (even with the same name) run under different namespaces")
        XCTAssertEqual(DesktopRunLogins.runKeychainNamespace(forProject: ""), "playground_run")
    }

    // MARK: the one-time removal

    func testRemovesOnlyTheSharedStoreAndMarksDone() throws {
        try makeKeychain("playground_run")                 // the shared store
        try makeKeychain("playground_run.project-a")        // a project's own
        try "keep".write(to: base.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)

        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: base))
        XCTAssertFalse(exists("playground_run"), "the shared store is gone")
        XCTAssertTrue(exists("playground_run.project-a"), "a project's own store is untouched")
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathComponent("projects.json").path),
                      "other data is untouched")
        XCTAssertTrue(markerExists, "the done mark is written")
    }

    func testSecondRunRemovesNothingMore() throws {
        try makeKeychain("playground_run")
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: base))
        XCTAssertFalse(exists("playground_run"))

        // A shared store reappearing after the mark is set must be left alone:
        // the one-time deletion has run, so a second launch deletes nothing.
        try makeKeychain("playground_run", value: "new")
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: base))
        XCTAssertTrue(exists("playground_run"), "once marked done, a later launch removes nothing more")
    }

    func testMarkIsSetOnlyAfterTheStoreIsGone() throws {
        // A crash after the store was removed but before the mark was written:
        // the next launch sees no mark, finds the store already gone, and just
        // writes the mark — nothing else is touched.
        try makeKeychain("playground_run.project-a")
        XCTAssertFalse(markerExists)
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: base), "an absent shared store counts as cleared")
        XCTAssertTrue(markerExists, "the mark is written once the store is gone")
        XCTAssertTrue(exists("playground_run.project-a"), "a project's own store is untouched")
    }
}
