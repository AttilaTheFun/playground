import Foundation

extension BundledToolchain {
    /// A Shaker scene is a core Wasm reactor with its own SDK and entry
    /// points. Compiling it never changes a SwiftUI project's last build.
    func compileScene(_ source: String, harness: String, sdkRoot: URL, run: Run) throws -> Data {
        guard source.utf16.count <= 131072 else { throw CompileError(diagnostics: "Scene source exceeds 128 KiB") }
        var sdk = try CompilerSDK.load(root: sdkRoot)
        sdk.archives.removeAll { $0.lastPathComponent.hasSuffix("_libFoundationNetworking.a") }
        sdk.exports = ["shakerPrepare", "shakerBuild", "shakerLength"]
        sdk.maximumMemoryBytes = 256 * 1024 * 1024
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scene-" + UUID().uuidString)
        // Keep both source and compiler output private even on a shared /tmp.
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Scene.swift")
        try (source + "\n" + harness).write(to: file, atomically: true, encoding: .utf8)
        return try compile(files: [file], sdk: sdk, temporaryRoot: dir, run: run)
    }
}
