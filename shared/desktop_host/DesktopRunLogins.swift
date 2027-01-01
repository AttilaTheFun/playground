// The desktop run keychain: one namespace per project id, and the one-time
// removal of the shared store runs used before that. Pure Foundation (no app
// or UI types), so it is tested alone on Linux (tests/desktop_run_logins).

import Foundation

/// A proof uses the shipping binaries in its own temporary installation.
/// Known Folder APIs can ignore a process's LOCALAPPDATA override. Bind the
/// profile to that installation and never take a path from a project.
struct DisposableDesktopProfile: Sendable {
    let id: UUID
    let support: URL

    init?(token: String, executable: URL, profile: URL) {
        guard let id = UUID(uuidString: token), token == id.uuidString else { return nil }
        let app = executable.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent()
        let run = app.deletingLastPathComponent()
        let expected = run.appendingPathComponent("profile", isDirectory: true)
        guard app.lastPathComponent == "app", run.lastPathComponent == token,
              run.deletingLastPathComponent().lastPathComponent == "proof",
              profile.standardizedFileURL.resolvingSymlinksInPath().path == expected.path,
              let marker = try? Data(contentsOf: run.appendingPathComponent(".disposable")),
              marker == Data(token.utf8) else { return nil }
        self.id = id
        support = expected
    }

    #if os(Windows)
    static let current: Self? = {
        let env = ProcessInfo.processInfo.environment
        guard let token = env["SHAKER_DISPOSABLE_WINDOWS_PROOF"] else { return nil }
        guard let user = env["USERPROFILE"],
              let value = Self(token: token, executable: URL(fileURLWithPath: CommandLine.arguments[0]),
                               profile: URL(fileURLWithPath: user, isDirectory: true)) else {
            // A misconfigured proof must never start against the user's files.
            exit(1)
        }
        return value
    }()
    #endif
}

enum DesktopRunLogins {
    /// The keychain namespace a project's run uses: its own, so one project's
    /// run logins stay apart from another's. A run always has a project id; an
    /// empty one (which shouldn't happen) gets a reserved name, never the old
    /// shared "shaker_run", so `clearSharedStore`'s deletion can't be
    /// undone by a later run writing there again.
    static func runKeychainNamespace(forProject project: String) -> String {
        #if os(Windows)
        if let profile = DisposableDesktopProfile.current {
            return "shaker_proof." + profile.id.uuidString + "." + project
        }
        #endif
        return project.isEmpty ? "shaker_run.unknown" : "shaker_run." + project
    }

    /// The keychain directory a namespace's items live in (isomer's
    /// NativeKeychainService off Apple: a directory per namespace under
    /// Application Support, a file per key).
    static func keychainDirectory(in baseDirectory: URL, namespace: String) -> URL {
        baseDirectory.appendingPathComponent("keychain-" + namespace, isDirectory: true)
    }

    /// The old shared "shaker_run" store, keyed by no project and so
    /// unmovable to one, removed once under `baseDirectory`. Crash-safe and
    /// idempotent: the marker is written only after the store is gone, and a
    /// second call (or one after a crash) removes nothing more and leaves
    /// every other keychain and file untouched. Returns whether the store is
    /// now absent (removed, or never there).
    @discardableResult
    static func clearSharedStore(in baseDirectory: URL) -> Bool {
        let fileManager = FileManager.default
        let marker = baseDirectory.appendingPathComponent(".shaker-cleared-shared-run-logins")
        if fileManager.fileExists(atPath: marker.path) { return true }
        let shared = keychainDirectory(in: baseDirectory, namespace: "shaker_run")
        try? fileManager.removeItem(at: shared)
        guard !fileManager.fileExists(atPath: shared.path) else { return false }
        _ = fileManager.createFile(atPath: marker.path, contents: nil)
        return true
    }

    /// `clearSharedStore` under the app's Application Support directory, at
    /// app launch.
    static func clearSharedStoreOnce() {
        #if os(Windows)
        guard DisposableDesktopProfile.current == nil else { return }
        #endif
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        clearSharedStore(in: support)
    }
}
