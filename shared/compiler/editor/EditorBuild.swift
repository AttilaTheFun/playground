import Foundation
import ShakerWorkspace

/// A developer explicitly selects the editor, helper modules and trusted
/// toolchain. No package manifest, site, field grant or client data is needed.
public struct EditorBuild {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private struct Module {
        let name: String
        var sources: [(path: String, text: String)] = []
    }

    private let modules: [Module]
    private let editor: String
    private let module: String

    /// Snapshot only the requested files. Dependencies are compiled in order
    /// of first mention and may import modules built earlier in that order.
    public init(package: URL, module: String, editor: String, sources: [String], dependencies: [String] = []) throws {
        func identifier(_ name: String) -> Bool {
            name != "_" && name.utf8.count <= 128 &&
                name.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil
        }
        guard identifier(module), identifier(editor) else {
            throw Failure("Use simple Swift identifiers for --module and --editor.")
        }
        guard !sources.isEmpty, sources.count + dependencies.count <= 64 else {
            throw Failure("Select one or more editor sources and at most 64 Swift files in total.")
        }
        guard let directory = try PackageDirectory(opening: package) else {
            throw Failure("Cannot open package folder \(package.path).")
        }
        let reserved = ["shakereditor", "userapp", "swift", "builtin", "swiftononesupport", "_concurrency"]
        var included = Set<String>()
        var remaining = 4 * 1024 * 1024
        var plan = [Module]()
        func add(_ name: String, path: String) throws {
            guard identifier(name), !reserved.contains(name.lowercased()) else {
                throw Failure("Choose a valid, non-reserved module name instead of \(name).")
            }
            guard path.hasPrefix("Sources/"), !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                  path.hasSuffix(".swift"), included.insert(path.lowercased()).inserted else {
                throw Failure("Select distinct .swift source files under Sources/. Check \(path).")
            }
            let text: String
            do {
                text = try ProjectExport.swiftSource(path, in: directory, limit: remaining)
                try ProjectExportInput.validateWasmSource(text)
            } catch ProjectExportError.tooLarge {
                throw Failure("The selected source exceeds 4 MiB at \(path).")
            } catch {
                throw Failure("\(path): \(error.localizedDescription)")
            }
            remaining -= text.utf8.count
            if let index = plan.firstIndex(where: { $0.name == name }) {
                plan[index].sources.append((path, text))
            } else {
                guard plan.count < 15, !plan.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                    throw Failure("Use at most 14 helper modules with distinct names. Check \(name).")
                }
                plan.append(Module(name: name, sources: [(path, text)]))
            }
        }
        for dependency in dependencies {
            guard let split = dependency.firstIndex(of: "=") else {
                throw Failure("Use --dependency ModuleName=Sources/ModuleName/File.swift for each helper source.")
            }
            let name = String(dependency[..<split])
            guard name != module else { throw Failure("Select \(module) files with --source.") }
            try add(name, path: String(dependency[dependency.index(after: split)...]))
        }
        for path in sources { try add(module, path: path) }
        self.modules = plan
        self.module = module
        self.editor = editor
    }

    /// Build a new artifact without evaluating the package or executing Wasm.
    /// The SDK and macro executable are trusted developer inputs.
    public func build(shaker: URL, swiftBin: URL, wasmRoot: URL, sdkRoot: URL,
                      macroPlugin: URL, output: URL) throws -> String {
        #if os(macOS) || os(Linux)
        let manager = FileManager.default
        guard output.pathExtension == "wasm", !manager.fileExists(atPath: output.path) else {
            throw Failure("Choose an unused .wasm output path. \(output.path)")
        }
        let frontend = swiftBin.appendingPathComponent("swift-frontend")
        let linker = swiftBin.appendingPathComponent("wasm-ld")
        for tool in [frontend, linker, macroPlugin] {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: tool.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  manager.isExecutableFile(atPath: tool.path), !tool.path.contains("#") else {
                throw Failure("Check the executable path \(tool.path).")
            }
        }
        let sysroot = wasmRoot.appendingPathComponent("WASI.sdk")
        let packaged = wasmRoot.appendingPathComponent("swift_static")
        let resources = manager.fileExists(atPath: packaged.path)
            ? packaged : wasmRoot.appendingPathComponent("swift.xctoolchain/usr/lib/swift_static")
        guard manager.fileExists(atPath: sysroot.appendingPathComponent("include/wasm32-wasip1/stdio.h").path),
              manager.fileExists(atPath: resources.appendingPathComponent("wasi/libswiftCore.a").path) else {
            throw Failure("Set --wasm-root to the Wasm SDK's wasm32-unknown-wasip1 folder or shaker_toolchain/data.")
        }
        let paths = CompilerArguments.Paths(wasiSDK: sysroot.path, swiftStatic: resources.path)
        let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let driver = SceneProcess(timeout: .seconds(90))
        let binary = scratch.appendingPathComponent("Editor.wasm")
        do {
            var sdk = try CompilerSDK.load(root: sdkRoot)
            guard manager.fileExists(atPath: sdk.moduleDirectory.appendingPathComponent("SwiftUI.swiftmodule").path),
                  !sdk.archives.isEmpty, sdk.archives.allSatisfy({ manager.fileExists(atPath: $0.path) }) else {
                throw Failure("Set --shaker-sdk to the complete Shaker SwiftUI SDK, including modules and archives.")
            }
            sdk.maximumMemoryBytes = 128 * 1024 * 1024
            sdk.exports = [
                "iso_hot_start", "iso_hot_render", "iso_hot_resize", "iso_hot_event",
                "iso_hot_alloc", "iso_hot_free", "iso_hot_set_color_scheme", "iso_hot_shutdown",
                "shaker_editor_load", "shaker_editor_change",
            ]
            let compiled = try compile(shaker: shaker, scratch: scratch, paths: paths, sdk: sdk) { tool, args, home in
                let executable = tool == .frontend ? frontend : linker
                let plugin = ["-warnings-as-errors", "-load-plugin-executable", macroPlugin.path + "#ShakerEditorMacros"]
                var environment = ["HOME": home]
                #if os(Linux)
                // The slim Linux compiler normally shares the host app's Swift
                // runtime. Let it find a system installation in the CLI too.
                let adjacent = swiftBin.deletingLastPathComponent().appendingPathComponent("lib/swift/linux/libswiftCore.so")
                if !manager.fileExists(atPath: adjacent.path) {
                    environment["LD_LIBRARY_PATH"] = "/usr/lib/swift/linux:/usr/local/swift/usr/lib/swift/linux"
                }
                #endif
                let result = driver.run(executable.path, tool == .frontend ? args + plugin : args, environment)
                if result.status != 0 && result.output.isEmpty {
                    return (result.status, "\(executable.lastPathComponent) exited with status \(result.status).")
                }
                return result
            }
            try compiled.write(to: binary, options: .withoutOverwriting)
        } catch let error as CompileError {
            throw Failure(error.diagnostics)
        }
        let artifact = try GuestEditorArtifact(selected: binary)
        #if os(macOS)
        let hash = driver.run("/usr/bin/shasum", ["-a", "256", binary.path], ["HOME": scratch.path])
        #else
        let hash = driver.run("/usr/bin/sha256sum", [binary.path], ["HOME": scratch.path])
        #endif
        let digest = String(hash.output.prefix(64))
        guard hash.status == 0, digest.count == 64, digest.allSatisfy(\.isHexDigit) else {
            throw Failure("Could not compute the editor's SHA-256. \(hash.output)")
        }
        try artifact.data.write(to: output, options: .withoutOverwriting)
        return digest
        #else
        throw Failure("Use a macOS or Linux development host to build a Wasm editor.")
        #endif
    }

    private func compile(shaker: URL, scratch: URL, paths: CompilerArguments.Paths, sdk: CompilerSDK,
                         invoke: (CompilerArguments.Tool, [String], String) -> (status: Int32, output: String)) throws -> Data {
        let runtime = ["EditableModel", "Editor", "EditorEndpoint", "Macros"].map {
            shaker.appendingPathComponent("Sources/ShakerEditor/\($0).swift")
        }
        let reactor = shaker.appendingPathComponent("shared/compiler/editor/Reactor.swift")
        guard (runtime + [reactor]).allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw Failure("Set --shaker-path to a trusted Shaker checkout containing ShakerEditor and its reactor.")
        }
        var libraries = [CompilerArguments.Library(name: "ShakerEditor", files: runtime)]
        var names = [String: String]()
        for module in modules {
            let inputs = try module.sources.map { path, text in
                let name = "EditorInput\(names.count).swift"
                names[name] = path
                let target = scratch.appendingPathComponent(name)
                try Data(text.utf8).write(to: target, options: .withoutOverwriting)
                return target
            }
            libraries.append(.init(name: module.name, files: inputs))
        }
        let bridge = scratch.appendingPathComponent("SelectedEditor.swift")
        let selection = "import \(module)\ntypealias GuestEditor = \(module).\(editor)\n"
        try Data(selection.utf8).write(to: bridge, options: .withoutOverwriting)
        do {
            return try CompilerArguments.build(files: [bridge, reactor], libraries: libraries, paths: paths,
                                               sdk: sdk, temporaryRoot: scratch, swift6: true, invoke: invoke)
        } catch let error as CompileError {
            throw Failure(ProjectExportInput.diagnostics(error.diagnostics, paths: names))
        }
    }
}
