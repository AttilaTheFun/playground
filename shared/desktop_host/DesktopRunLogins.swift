// The desktop run keychain: one namespace per project id, and the one-time
// removal of the shared store runs used before that. Pure Foundation (no app
// or UI types), so it is tested alone on Linux (tests/desktop_run_logins).

import Foundation

enum DesktopRunLogins {
    /// The keychain namespace a project's run uses: its own, so one project's
    /// run logins stay apart from another's. A run always has a project id; an
    /// empty one (which shouldn't happen) gets a reserved name, never the old
    /// shared "playground_run", so `clearSharedStore`'s deletion can't be
    /// undone by a later run writing there again.
    static func runKeychainNamespace(forProject project: String) -> String {
        project.isEmpty ? "playground_run.unknown" : "playground_run." + project
    }

    /// The keychain directory a namespace's items live in (isomer's
    /// NativeKeychainService off Apple: a directory per namespace under
    /// Application Support, a file per key).
    static func keychainDirectory(in baseDirectory: URL, namespace: String) -> URL {
        baseDirectory.appendingPathComponent("keychain-" + namespace, isDirectory: true)
    }

    /// The old shared "playground_run" store, keyed by no project and so
    /// unmovable to one, removed once under `baseDirectory`. Crash-safe and
    /// idempotent: the marker is written only after the store is gone, and a
    /// second call (or one after a crash) removes nothing more and leaves
    /// every other keychain and file untouched. Returns whether the store is
    /// now absent (removed, or never there).
    @discardableResult
    static func clearSharedStore(in baseDirectory: URL) -> Bool {
        let fileManager = FileManager.default
        let marker = baseDirectory.appendingPathComponent(".playground-cleared-shared-run-logins")
        if fileManager.fileExists(atPath: marker.path) { return true }
        let shared = keychainDirectory(in: baseDirectory, namespace: "playground_run")
        try? fileManager.removeItem(at: shared)
        guard !fileManager.fileExists(atPath: shared.path) else { return false }
        fileManager.createFile(atPath: marker.path, contents: nil)
        return true
    }

    /// `clearSharedStore` under the app's Application Support directory, at
    /// app launch.
    static func clearSharedStoreOnce() {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        clearSharedStore(in: support)
    }
}
