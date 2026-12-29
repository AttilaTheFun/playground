#if os(macOS) && canImport(ShakerStudio)
    import Foundation
    import ShakerStudio

    private struct SceneBuildError: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    func installSceneCompiler() {
        guard ToolchainCompiler.bundledToolchain != nil,
            let sdkRoot = Bundle.main.resourceURL?.appendingPathComponent("scene_sdk"),
            let harnessURL = Bundle.main.url(forResource: "SceneHarness", withExtension: "txt"),
            FileManager.default.fileExists(atPath: sdkRoot.appendingPathComponent("manifest.json").path)
        else { return }

        StudioSceneCompiler.compile = { source in
            try await Task.detached(priority: .userInitiated) {
                do {
                    guard let driver = ToolchainCompiler.bundledToolchain else {
                        throw SceneBuildError(description: "Missing bundled scene compiler")
                    }
                    let harness = try String(contentsOf: harnessURL, encoding: .utf8)
                    return try ToolchainCompiler.queue.sync {
                        try driver.compileScene(
                            source, harness: harness, sdkRoot: sdkRoot, run: ToolchainCompiler.spawn)
                    }
                } catch let error as CompileError {
                    throw SceneBuildError(description: String(error.diagnostics.prefix(4096)))
                }
            }.value
        }
    }
#endif
