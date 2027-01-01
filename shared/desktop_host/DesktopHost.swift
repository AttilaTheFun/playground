// Shaker's host on Linux and Windows, set as `ShakerHost.service`
// before the app starts. The app is drawn by its own renderer (OpenGL on
// Linux, Direct3D on Windows); a project's build runs in a window of its
// own: the platform's WasmKit loader (shaker_wasm_loader, beside the
// app) as a child process. A project compiles with the compiler the app
// carries beside it (shaker_toolchain: swift-frontend and wasm-ld, run
// as processes; shared/compiler) against the Shaker SDK beside it
// (shaker_sdk).

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import ShakerWorkspace
import SwiftUI

final class DesktopHost: ShakerHostService, @unchecked Sendable {
    /// The last successful build, for `run`.
    private var lastBuild: Data?

    func capabilities() -> String {
        // Package editing is available even without a bundled compiler.
        "projects"
    }

    func compile(source: String) async throws -> String {
        #if os(Windows)
        if let issue = DesktopCompiler.problem(for: .reactor) { return issue }
        #endif
        guard let toolchain = DesktopCompiler.toolchain else { return DesktopCompiler.status }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("shaker-source-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = work.appendingPathComponent("App.swift")
        try Data(source.utf8).write(to: file)
        let result = await Task.detached {
            Result { try toolchain.compile(files: [file], sdk: try DesktopCompiler.sdk(), run: DesktopCompiler.run) }
        }.value
        switch result {
        case .success(let wasm):
            lastBuild = wasm
            print("[shaker] compiled \(wasm.count) bytes")
            return ""
        case .failure(let error):
            return (error as? CompileError)?.diagnostics ?? "\(error)"
        }
    }

    func toolchainStatus() -> String { DesktopCompiler.status }

    /// A build in the loader's window: its bytes in a file of their own. The
    /// project id names the run's keychain namespace, so each project's run
    /// logins stay apart.
    func start(_ bytes: Data, project: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shaker-runs", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(project.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".wasm")
        try bytes.write(to: file)
        #if os(Windows)
        let loaderName = "shaker_wasm_loader.exe"
        #else
        let loaderName = "shaker_wasm_loader"
        #endif
        guard let loader = DesktopFiles.resource(loaderName) else { throw HostError("\(loaderName) is not beside the app") }
        try await MainActor.run { try DesktopRun.shared.start(loader: loader, reactor: file.fileSystemPath, project: project) }
    }

    func run(project: String) async throws -> String {
        guard let lastBuild else { throw HostError("nothing built yet") }
        try await start(lastBuild, project: project)
        return "running in its own window"
    }

    func stop() { MainActor.assumeIsolated { DesktopRun.shared.stop() } }
    func logs() -> String { MainActor.assumeIsolated { DesktopRun.shared.log } }

    func webRunSite() -> String { "" }
    func lastBuildPath() -> String { "" }
    func legacyFiles() -> String { "{}" }
    func uiTree() -> String { "the run is in its own window" }
    func tap(target: String) async throws -> String { "the run is in its own window" }
    func typeText(target: String, text: String) async throws -> String { "the run is in its own window" }
    func submit(target: String) async throws -> String { "the run is in its own window" }
    func swipe(target: String, dx: Double, dy: Double) async throws -> String { "the run is in its own window" }
}

struct HostError: LocalizedError, CustomStringConvertible {
    var errorDescription: String? { description }
    let description: String
    init(_ description: String) { self.description = description }
}

/// Where the app's files are: beside its executable (a packaged app), or
/// in its Bazel runfiles (`bazel run`).
enum DesktopFiles {
    static var executableDirectory: URL {
        URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    }

    /// `name` beside the executable, else anywhere under RUNFILES_DIR's
    /// _main tree.
    static func resource(_ name: String) -> URL? {
        let beside = executableDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: beside.path) { return beside }
        #if os(Windows)
        // Bazel normally uses a manifest on Windows. Resolve only the
        // starter package declared in the executable's data.
        if name == "Examples.zip" {
            let file = ProcessInfo.processInfo.environment["RUNFILES_MANIFEST_FILE"]
                ?? (CommandLine.arguments[0] + ".runfiles_manifest")
            let prefix = "_main/shared/app/Examples.zip "
            if let manifest = try? String(contentsOfFile: file, encoding: .utf8),
               let line = manifest.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) }) {
                return URL(fileURLWithPath: String(line.dropFirst(prefix.count)))
            }
        }
        #endif
        guard let runfiles = ProcessInfo.processInfo.environment["RUNFILES_DIR"] else { return nil }
        let root = URL(fileURLWithPath: runfiles).appendingPathComponent("_main")
        // Bazel exposes the compiler directory through a symlink. The
        // enumerator visits the link but skips the tree underneath it.
        if name == "shaker_toolchain" {
            let compiler = root.appendingPathComponent("shared/compiler/toolchain/shaker_toolchain")
            if FileManager.default.fileExists(atPath: compiler.path) { return compiler }
        }
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in walker where url.lastPathComponent == name { return url }
        return nil
    }

    /// The release's version: version.txt beside the app (written when it
    /// is packaged), else the version this source was committed at.
    static var version: String {
        resource("version.txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ProjectTemplate.buildVersion
    }
}

/// Reuse the package compiler's multi-file staging and diagnostics with
/// the desktop app's bundled compiler and WebAssembly SDK.
enum ToolchainCompiler {
    static func compile(files: [URL], libraries: [CompilerArguments.Library] = [],
                        mode: CompilerArguments.Output = .reactor) throws -> Data {
        #if os(Windows)
        if let issue = DesktopCompiler.problem(for: mode) { throw CompileError(diagnostics: issue) }
        #endif
        guard let compiler = DesktopCompiler.toolchain else {
            throw CompileError(diagnostics: DesktopCompiler.status)
        }
        return try compiler.compile(files: files, libraries: libraries, sdk: DesktopCompiler.sdk(),
                                    mode: mode, run: DesktopCompiler.run)
    }
}

/// The compiler beside the app, and how its tools run.
enum DesktopCompiler {
    static let toolchain = DesktopFiles.resource("shaker_toolchain").flatMap(BundledToolchain.at)

    #if os(Windows)
    static let packageCapabilities = WindowsToolchain.capabilities(in: DesktopFiles.executableDirectory)

    static func problem(for mode: CompilerArguments.Output) -> String? {
        let product: WindowsToolchain.Product = switch mode {
        case .library: .library
        case .command: .command
        case .reactor: .application
        }
        return WindowsToolchain.problem(in: DesktopFiles.executableDirectory, for: product)
    }
    #endif

    static var status: String {
        #if os(Windows)
        if let issue = problem(for: .reactor) { return issue }
        #endif
        return toolchain == nil
            ? "none: shaker_toolchain is not beside the app"
            : "Swift toolchain beside the app (swift-frontend and wasm-ld)"
    }

    static func sdk() throws -> CompilerSDK {
        guard let root = DesktopFiles.resource("shaker_sdk") else {
            throw CompileError(diagnostics: "shaker_sdk is not beside the app")
        }
        return try CompilerSDK.load(root: root)
    }

    /// A tool as a child process, in the app's environment (on Linux its
    /// LD_LIBRARY_PATH: the Swift runtime the frontend loads) with
    /// `environment` over it; its output and errors together.
    static func run(_ tool: String, _ arguments: [String], _ environment: [String: String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(tool): \(error)") }
        // Read before waiting: a full pipe would block the tool.
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

/// The run cover on the desktop: the reactor draws in its own window; this
/// says so, offers Stop, and comes down when that window closes.
struct DesktopRunSurface: View {
    let onStopped: () -> Void
    private var run = DesktopRun.shared

    init(onStopped: @escaping () -> Void) { self.onStopped = onStopped }

    var body: some View {
        VStack(spacing: 16) {
            switch run.state {
            case .running:
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 40)).foregroundColor(.secondary)
                Text("Running in its own window").font(.title2)
                Text("Close that window, or stop it here.").foregroundColor(.secondary)
                Button("Stop") { run.stop() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("stop-run")
            case .failed(let status):
                Text("The app stopped unexpectedly").font(.title2)
                Text("The WebAssembly loader exited with status \(status).")
                Button("Close") { run.stop() }.buttonStyle(.borderedProminent)
            case .closed:
                Color.clear
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if run.state == .closed { onStopped() } }
        .onChange(of: run.state) { state in
            if state == .closed { onStopped() }
        }
    }
}
