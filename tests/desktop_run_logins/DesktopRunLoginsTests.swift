import Foundation
import XCTest

#if !canImport(Security)
import IsomerNativePlatformServices
#endif

/// `DesktopRunLogins` keeps each project's run logins under its own keychain
/// namespace and removes the old shared "playground_run" store once. The
/// removal is checked against Isomer's own keychain service — not a folder
/// the test makes — so a change to where Isomer stores logins can't let the
/// test pass while deleting nothing. (Isomer's desktop keychain is file-based
/// off Apple; on Apple it is the system keychain, and the desktop host does
/// not run there, so the removal test is skipped under `canImport(Security)`.)
final class DesktopRunLoginsTests: XCTestCase {
    // MARK: namespaces — one per project id, never the shared name

    func testEachProjectHasItsOwnNamespace() {
        let a = DesktopRunLogins.runKeychainNamespace(forProject: "11111111-A")
        let b = DesktopRunLogins.runKeychainNamespace(forProject: "22222222-B")
        XCTAssertEqual(a, "playground_run.11111111-A")
        XCTAssertEqual(b, "playground_run.22222222-B")
        XCTAssertNotEqual(a, b, "two projects (even with the same name) run under different namespaces")
        // An empty id never resurrects the shared "playground_run" store.
        XCTAssertEqual(DesktopRunLogins.runKeychainNamespace(forProject: ""), "playground_run.unknown")
        XCTAssertNotEqual(DesktopRunLogins.runKeychainNamespace(forProject: ""), "playground_run")
    }

    #if !canImport(Security)
    // MARK: the one-time removal, against Isomer's real keychain service

    func testClearRemovesIsomersSharedStoreOnceAndKeepsEverythingElse() async throws {
        let fileManager = FileManager.default
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try fileManager.createDirectory(at: support, withIntermediateDirectories: true)
        let marker = support.appendingPathComponent(".playground-cleared-shared-run-logins")
        let other = support.appendingPathComponent("run-logins-test-other.json")
        let project = "playground_run.run-logins-test-\(UUID().uuidString)"
        let shared = NativeKeychainService(namespace: "playground_run")
        let own = NativeKeychainService(namespace: project)

        // Clean slate for the parts this test owns.
        try? fileManager.removeItem(at: marker)
        try? fileManager.removeItem(at: DesktopRunLogins.keychainDirectory(in: support, namespace: "playground_run"))
        try? await own.delete(key: "token")
        defer {
            try? fileManager.removeItem(at: marker)
            try? fileManager.removeItem(at: DesktopRunLogins.keychainDirectory(in: support, namespace: "playground_run"))
            try? fileManager.removeItem(at: DesktopRunLogins.keychainDirectory(in: support, namespace: project))
            try? fileManager.removeItem(at: other)
        }

        // A login in the shared store, a login in a project's own store, and
        // some other file — all through the real services / disk.
        try await shared.set(value: Array("shared-secret".utf8), for: "token")
        try await own.set(value: Array("project-secret".utf8), for: "token")
        try "{}".write(to: other, atomically: true, encoding: .utf8)
        _ = try await shared.get(key: "token")   // it is there to begin with

        // First launch: the shared store goes; nothing else does.
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: support))
        var sharedGone = false
        do { _ = try await shared.get(key: "token") } catch { sharedGone = true }
        XCTAssertTrue(sharedGone, "the shared store's login is gone")
        let ownToken = try await own.get(key: "token")
        XCTAssertEqual(ownToken, Array("project-secret".utf8), "a project's own login is kept")
        XCTAssertTrue(fileManager.fileExists(atPath: other.path), "other data is untouched")
        XCTAssertTrue(fileManager.fileExists(atPath: marker.path), "the done mark is written")

        // Second launch: a shared store that reappears is left alone.
        try await shared.set(value: Array("again".utf8), for: "token")
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: support))
        let sharedAgain = try await shared.get(key: "token")
        XCTAssertEqual(sharedAgain, Array("again".utf8),
                       "once marked done, a later launch removes nothing more")

        // A crash that lost the mark: a later launch clears again and re-marks.
        try fileManager.removeItem(at: marker)
        XCTAssertTrue(DesktopRunLogins.clearSharedStore(in: support))
        var clearedAgain = false
        do { _ = try await shared.get(key: "token") } catch { clearedAgain = true }
        XCTAssertTrue(clearedAgain, "with the mark lost, a later launch removes the shared store again")
        XCTAssertTrue(fileManager.fileExists(atPath: marker.path), "and re-writes the mark")
    }
    #endif
}
