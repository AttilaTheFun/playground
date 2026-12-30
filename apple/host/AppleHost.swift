// Shaker's host on Apple platforms (iOS and macOS), set as
// `ShakerHost.service` before the app starts: the shared shell's
// compiler and runs. It compiles (ToolchainCompiler: the swift-frontend and
// lld the app carries, or the host toolchain on the simulator), runs a
// build in a WasmView (AppleRun), hands the shared app's web run its bundled
// site (WebRunServer serves it).

import Foundation
import Isomer
import Metal
import SwiftUI

final class AppleHost: ShakerHostService, @unchecked Sendable {
    /// The last successful build (a project's), for run and the web run.
    private var lastBuild: Data?
    private let lastBuildFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("shaker-build-\(UUID().uuidString).wasm")
    private var webBuildPath = ""

    // WasmView exports this build flag exactly where it links GPUTreeView.
    // A host may still have no Metal device, for example in a VM.
    private static let projectRendererAvailable: Bool = {
        #if ISO_GPU_TREE_VIEW
        return MTLCreateSystemDefaultDevice() != nil
        #else
        return false
        #endif
    }()

    // Read once per process, including when a window closes and reopens.
    // The picker always reads the saved value, even during an override.
    static let shellRenderer: String? = {
        guard MTLCreateSystemDefaultDevice() != nil else { return nil }
        let override = ProcessInfo.processInfo.environment["ISO_SHAKER_RENDERER"]
        let saved = UserDefaults.standard.string(forKey: "dev.isomer.shaker.graphics.nextRenderer")
        switch override {
        case "metal", "component": return override
        default: return saved == "metal" ? "metal" : "component"
        }
    }()

    func capabilities() -> String {
        // "engines": a build runs on WasmKit or in a web view (AppleRun.Engine).
        // "timings": a run can show its engine's timings (AppleRunSurface).
        let base = "projects,engines,timings,web-run"
        var result = Self.projectRendererAvailable ? base + ",project-renderer" : base
        if let shell = Self.shellRenderer {
            result += ",shell-renderer"
            if shell == "metal" { result += ",shell-metal" }
        }
        return result
    }

    // MARK: Compiling

    func compile(source: String) async throws -> String {
        let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shaker-source-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = work.appendingPathComponent("App.swift")
        try Data(source.utf8).write(to: file)
        let result = await Task.detached { Result { try ToolchainCompiler.compile(files: [file]) } }.value
        switch result {
        case .success(let wasm):
            lastBuild = wasm
            // A failed write must never let a web preview use older bytes.
            webBuildPath = ""
            if (try? wasm.write(to: lastBuildFile, options: .atomic)) != nil {
                webBuildPath = lastBuildFile.path
            }
            NSLog("[shaker] compiled %d bytes", wasm.count)
            return ""
        case .failure(let error):
            return (error as? CompileError)?.diagnostics ?? "\(error)"
        }
    }

    func toolchainStatus() -> String {
        ToolchainCompiler.availability ?? "Swift toolchain in the app (swift-frontend and wasm-ld)"
    }

    // MARK: Running

    func run(project: String) async throws -> String {
        guard let wasm = lastBuild else { throw HostError("nothing built yet") }
        await MainActor.run {
            AppleRun.shared.start(.init(wasm: wasm, label: "run", projectID: project, environment: [:]))
        }
        return "running"
    }

    func stop() {
        MainActor.assumeIsolated { AppleRun.shared.stop() }
    }

    func logs() -> String {
        MainActor.assumeIsolated { AppleRun.shared.logs }
    }

    /// The web-run site the app bundles. rules_apple flattens tree-artifact
    /// resources into the bundle root (index.html, hot_host.js, runtime/
    /// beside Info.plist); a named shaker_site folder is taken too.
    static var webRunSite: URL? {
        Bundle.main.url(forResource: "shaker_site", withExtension: nil) ?? Bundle.main.resourceURL
    }

    func webRunSite() -> String { Self.webRunSite?.path ?? "" }

    func lastBuildPath() -> String { webBuildPath }

    // MARK: Driving the run

    func uiTree() -> String { MainActor.assumeIsolated { AppleRun.shared.treeDump() } }
    func tap(target: String) async throws -> String { await MainActor.run { AppleRun.shared.tap(target) } }
    func typeText(target: String, text: String) async throws -> String { await MainActor.run { AppleRun.shared.type(target, text: text) } }
    func submit(target: String) async throws -> String { await MainActor.run { AppleRun.shared.submit(target) } }
    func swipe(target: String, dx: Double, dy: Double) async throws -> String {
        await AppleRun.shared.swipe(target, dx: dx, dy: dy)
    }

    /// The projects as Shaker kept them before 0.38
    /// (Documents/Projects/<id>/project.json and files/App.swift), in the
    /// shared store's layout (shaker/projects.json, shaker/<id>/App.swift).
    func legacyFiles() -> String {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects", isDirectory: true)
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var files: [String: JSONValue] = [:]
        var index: [(created: Double, entry: JSONValue)] = []
        for id in ids {
            let directory = root.appendingPathComponent(id, isDirectory: true)
            guard let meta = try? Data(contentsOf: directory.appendingPathComponent("project.json")),
                  let json = parseJSON(String(decoding: meta, as: UTF8.self)), let name = json["name"].string,
                  let source = try? Data(contentsOf: directory.appendingPathComponent("files/App.swift")) else { continue }
            files["shaker/\(id)/App.swift"] = .string(source.base64EncodedString())
            index.append((json["createdAt"].double ?? 0, .object(["id": .string(id), "name": .string(name)])))
        }
        guard !index.isEmpty else { return "{}" }
        let projects = JSONValue.object(["projects": .array(index.sorted { $0.created < $1.created }.map(\.entry)), "selection": .null])
        files["shaker/projects.json"] = .string(Data(projects.encoded().utf8).base64EncodedString())
        return JSONValue.object(files).encoded()
    }
}

struct HostError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
