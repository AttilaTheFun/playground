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
            let job = SceneProcess()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { completion in
                    ToolchainCompiler.queue.async {
                        do {
                            guard let driver = ToolchainCompiler.bundledToolchain else {
                                throw SceneBuildError(description: "Missing bundled scene compiler")
                            }
                            let harness = try String(contentsOf: harnessURL, encoding: .utf8)
                            let bytes = try driver.compileScene(source, harness: harness, sdkRoot: sdkRoot) {
                                job.run($0, $1, $2)
                            }
                            completion.resume(returning: bytes)
                        } catch let error as CompileError {
                            completion.resume(
                                throwing: SceneBuildError(description: String(error.diagnostics.prefix(4096))))
                        } catch {
                            completion.resume(throwing: error)
                        }
                    }
                }
            } onCancel: {
                job.cancel()
            }
        }
    }
#endif
