// Compile the editable Eclipse example with the
// bundled desktop compiler. Run from tests/e2e/desktop_scene.cjs.
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let sdk = URL(fileURLWithPath: CommandLine.arguments[2])
let output = URL(fileURLWithPath: CommandLine.arguments[3])
guard let driver = BundledToolchain.at(root) else { fatalError("Missing desktop toolchain") }
let harness = try String(contentsOfFile: "web/shaker_web_application/SceneHarness.txt", encoding: .utf8)
let text = try String(contentsOfFile: "docs/scenes/Eclipse.swift", encoding: .utf8)
func compile(_ source: String) throws -> Data {
    try driver.compileScene(source, harness: harness, sdkRoot: sdk) { tool, args, env in
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.environment = env
        #if os(Linux)
            process.environment?["LD_LIBRARY_PATH"] =
                root.deletingLastPathComponent().appendingPathComponent("lib").path
        #endif
        process.standardError = pipe
        process.standardOutput = pipe
        do { try process.run() } catch { return (1, String(describing: error)) }
        let content = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: content, as: UTF8.self))
    }
}

do {
    try compile(text).write(to: output)
    do {
        _ = try compile("func makeScene( {")
        fatalError("Invalid source compiled")
    } catch let error as CompileError {
        precondition(error.diagnostics.contains("Scene.swift"), error.diagnostics)
    }
} catch let error as CompileError {
    fatalError(error.diagnostics)
}
