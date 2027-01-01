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
    private let provider: String
    private let module: String
    private enum Kind: String { case editor, tool }
    private let kind: Kind

    /// Snapshot only the requested files. Dependencies are compiled in order
    /// of first mention and may import modules built earlier in that order.
    public init(package: URL, module: String, editor: String, sources: [String], dependencies: [String] = []) throws {
        try self.init(package: package, module: module, kind: .editor, provider: editor,
                      sources: sources, dependencies: dependencies)
    }

    public init(package: URL, module: String, tool: String, sources: [String], dependencies: [String] = []) throws {
        try self.init(package: package, module: module, kind: .tool, provider: tool,
                      sources: sources, dependencies: dependencies)
    }

    private init(package: URL, module: String, kind: Kind, provider: String,
                 sources: [String], dependencies: [String]) throws {
        func identifier(_ name: String) -> Bool {
            name != "_" && name.utf8.count <= 128 &&
                name.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil
        }
        let names = provider.split(separator: ".", omittingEmptySubsequences: false)
        guard identifier(module), (kind == .tool || names.count == 1), provider.utf8.count <= 180,
              names.allSatisfy({ identifier(String($0)) }) else {
            throw Failure("Use simple Swift identifiers for --module and --\(kind.rawValue).")
        }
        guard !sources.isEmpty, sources.count + dependencies.count <= 64 else {
            throw Failure("Select one or more \(kind.rawValue) sources and at most 64 Swift files in total.")
        }
        guard let directory = try PackageDirectory(opening: package) else {
            throw Failure("Cannot open package folder \(package.path).")
        }
        let reserved = ["shakereditor", "userapp", "swift", "builtin", "swiftononesupport", "_concurrency"]
            + (kind == .tool ? ["shaker", "shakereditordescription", "shakermedia"] : [])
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
                let helpers = kind == .tool ? 12 : 14
                guard plan.count <= helpers, !plan.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                    throw Failure("Use at most \(helpers) helper modules with distinct names. Check \(name).")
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
        self.kind = kind
        self.provider = provider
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
            if kind == .tool {
                sdk.valueModuleDirectory = try Self.valueModules(in: sdk.moduleDirectory, scratch: scratch)
            }
            sdk.exports = kind == .tool ? ["shaker_tool_alloc", "shaker_tool_call"] : [
                "iso_hot_start", "iso_hot_render", "iso_hot_resize", "iso_hot_event",
                "iso_hot_alloc", "iso_hot_free", "iso_hot_set_color_scheme", "iso_hot_shutdown",
                "shaker_editor_load", "shaker_editor_change",
            ]
            let compiled = try compile(shaker: shaker, scratch: scratch, paths: paths, sdk: sdk) { tool, args, home in
                let executable = tool == .frontend ? frontend : linker
                let plugin = ["-warnings-as-errors", "-load-plugin-executable", macroPlugin.path + "#ShakerEditorMacros"]
                var environment = ["HOME": home]
                #if os(Linux)
                // A full Swift toolchain uses its own RUNPATH. The slim one
                // shares the Linux app's lib/ directory (package.sh). This
                // subprocess has a clean environment even under run.sh.
                let usr = swiftBin.deletingLastPathComponent()
                if !manager.fileExists(atPath: usr.appendingPathComponent("lib/swift/linux/libswiftCore.so").path) {
                    let toolchain = usr.deletingLastPathComponent()
                    let runtime = toolchain.deletingLastPathComponent().appendingPathComponent("lib")
                    if swiftBin.lastPathComponent == "bin", usr.lastPathComponent == "usr",
                       toolchain.lastPathComponent == "shaker_toolchain",
                       manager.fileExists(atPath: runtime.appendingPathComponent("libswiftCore.so").path) {
                        environment["LD_LIBRARY_PATH"] = runtime.path
                    } else {
                        environment["LD_LIBRARY_PATH"] = "/usr/lib/swift/linux:/usr/local/swift/usr/lib/swift/linux"
                    }
                }
                #endif
                let result = driver.run(executable.path, tool == .frontend ? args + plugin : args, environment)
                if result.status != 0 && result.output.isEmpty {
                    return (result.status, "\(executable.lastPathComponent) exited with status \(result.status).")
                }
                return result
            }
            if kind == .tool, compiled.count > ToolModule.limit {
                throw Failure("The compiled tool is \(compiled.count) bytes. Use an optimized SDK and keep it under 32 MiB.")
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
            throw Failure("Could not compute the \(kind.rawValue)'s SHA-256. \(hash.output)")
        }
        try artifact.data.write(to: output, options: .withoutOverwriting)
        return digest
        #else
        throw Failure("Use a macOS or Linux development host to build a Wasm \(kind.rawValue).")
        #endif
    }

    /// Use the same headless SDK as a SwiftPM command. A package's own
    /// SwiftUI views can still live beside its portable source files.
    private static func valueModules(in directory: URL, scratch: URL) throws -> URL {
        let manager = FileManager.default
        let destination = scratch.appendingPathComponent("ValueModules")
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        let modules = [
            "Foundation", "FoundationEssentials", "Dispatch", "IsomerDispatchTime",
            "IsomerFoundation", "IsomerFFI", "IsomerPortable", "InternalCollectionsUtilities",
            "OrderedCollections", "_RopeModule", "DequeModule",
        ]
        for name in modules {
            let file = directory.appendingPathComponent(name + ".swiftmodule")
            if manager.fileExists(atPath: file.path) {
                try manager.copyItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent))
            }
        }
        return destination
    }

    private func compile(shaker: URL, scratch: URL, paths: CompilerArguments.Paths, sdk: CompilerSDK,
                         invoke: (CompilerArguments.Tool, [String], String) -> (status: Int32, output: String)) throws -> Data {
        var libraries = [CompilerArguments.Library]()
        func library(_ name: String, _ files: [String]) {
            libraries.append(.init(name: name, files: files.map {
                shaker.appendingPathComponent("Sources/\(name)/\($0).swift")
            }))
        }
        var runtime = ["EditableModel", "Editor", "EditorEndpoint", "Macros"]
        if kind == .tool {
            library("ShakerEditorDescription", ["Configuration", "ToolRegistration", "ToolSetting", "ToolMessage"])
            library("ShakerMedia", ["MediaBuffers", "MediaBytes"])
            runtime += ["Tool", "ToolContext", "ToolEndpoint", "ToolFields", "ToolPanel",
                        "ToolParameters", "ToolPreview", "ToolRegistry"]
        }
        library("ShakerEditor", runtime)
        let file = kind == .tool ? "ToolReactor.swift" : "Reactor.swift"
        let reactor = shaker.appendingPathComponent("shared/compiler/editor/" + file)
        guard (libraries.flatMap(\.files) + [reactor]).allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw Failure("Set --shaker-path to a trusted Shaker checkout containing ShakerEditor and its reactor.")
        }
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
        let selection: String
        if kind == .tool {
            selection = """
            import \(module)
            typealias GuestTool = \(module).\(provider)
            let guestToolID = "\(module).\(provider)"
            """
        } else {
            selection = "import \(module)\ntypealias GuestEditor = \(module).\(provider)\n"
        }
        try Data(selection.utf8).write(to: bridge, options: .withoutOverwriting)
        do {
            return try CompilerArguments.build(files: [bridge, reactor], libraries: libraries, paths: paths,
                                               sdk: sdk, temporaryRoot: scratch, swift6: true, invoke: invoke)
        } catch let error as CompileError {
            throw Failure(ProjectExportInput.diagnostics(error.diagnostics, paths: names))
        }
    }
}
