// Compile the editable Eclipse example with the
// bundled desktop compiler. Run from tests/e2e/desktop_scene.cjs.
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let sdk = URL(fileURLWithPath: CommandLine.arguments[2])
let output = URL(fileURLWithPath: CommandLine.arguments[3])
guard let driver = BundledToolchain.at(root) else { fatalError("Missing desktop toolchain") }
let harness = try String(contentsOfFile: "web/shaker_web_application/SceneHarness.txt", encoding: .utf8)
let text = try String(contentsOfFile: "docs/scenes/Eclipse.swift", encoding: .utf8)
func compile(_ source: String, cancelling stage: Int? = nil) throws -> Data {
    let job = SceneProcess()
    var invocations = 0
    var startedPID: Int32?
    var buildDirectory: String?
    defer {
        if let dir = buildDirectory {
            let parent = URL(fileURLWithPath: dir).deletingLastPathComponent()
            precondition(!FileManager.default.fileExists(atPath: parent.path))
        }
        if let pid = startedPID { precondition(kill(pid, 0) == -1 && errno == ESRCH, "Compiler process leaked") }
    }
    return try driver.compileScene(source, harness: harness, sdkRoot: sdk) { tool, args, env in
        invocations += 1
        var environment = env
        buildDirectory = env["HOME"]
        guard let buildDirectory else { fatalError("Missing working directory") }
        let parent = URL(fileURLWithPath: buildDirectory).deletingLastPathComponent()
        precondition(parent.lastPathComponent.hasPrefix("scene-"))
        let attributes = try? FileManager.default.attributesOfItem(atPath: parent.path)
        precondition((attributes?[.posixPermissions] as? NSNumber)?.intValue == 0o700)
        #if os(Linux)
            environment["LD_LIBRARY_PATH"] = root.deletingLastPathComponent().appendingPathComponent("lib").path
        #endif
        return job.run(tool, args, environment) { pid in
            startedPID = pid
            if invocations == stage { job.cancel() }
        }
    }
}

func checkDeadline() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    var pid: Int32?
    let job = SceneProcess(timeout: .milliseconds(250))
    let result = job.run("/bin/sleep", ["10"], ["HOME": dir.path]) { pid = $0 }
    precondition(result.output.contains("timed out"), result.output)
    guard let pid else { fatalError("Timeout test did not start a process") }
    precondition(kill(pid, 0) == -1 && errno == ESRCH)
    let residue = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    precondition(residue.isEmpty)
}

try checkDeadline()
for stage in [1, 2] {
    do {
        _ = try compile(text, cancelling: stage)
        fatalError("Compiler ignored cancellation")
    } catch let error as CompileError {
        precondition(error.diagnostics.contains("cancelled"), error.diagnostics)
    }
}
print("Cancelled frontend and linker, checked deadline, process exit and directory cleanup")

do {
    try compile(text).write(to: output)
    // Exercise the worker deadline with actual user code. Never call it in the host.
    let loop = "import ShakerScene\nfunc makeScene() -> Scene { while true {} }"
    try compile(loop).write(to: output.appendingPathExtension("loop"))
    do {
        _ = try compile("func makeScene( {")
        fatalError("Invalid source compiled")
    } catch let error as CompileError {
        precondition(error.diagnostics.contains("Scene.swift"), error.diagnostics)
    }
} catch let error as CompileError {
    fatalError(error.diagnostics)
}
