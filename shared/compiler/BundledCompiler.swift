// What every Shaker that carries its compiler shares: the SDK a project
// compiles against (CompilerSDK), the compiler's errors, and the build with
// a toolchain the app carries as files (BundledToolchain: swift-frontend and
// wasm-ld run as processes, on the Mac, Linux and Windows). The iPhone links
// the same compiler into the app instead (apple/compiler/EmbeddedCompiler);
// all of them pass CompilerArguments'.

import Foundation

extension URL {
    /// The path as the platform's tools take it: on Windows `C:\...`, where
    /// `path` is `/C:/...` (which a tool reads as a directory of the
    /// current drive's root).
    var fileSystemPath: String {
        withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? path
    }
}

/// A failed build: the compiler's or the linker's diagnostics.
struct CompileError: Error {
    var diagnostics: String
}

/// The Shaker SDK (the shaker_sdk bundle: the slim SwiftUI module,
/// the hot bridge and their wasm32 archives, and a manifest).
struct CompilerSDK {
    var root: URL
    var moduleDirectory: URL
    var archives: [URL]
    /// The hosts' entries (isomer 0.31's SDKs list them): exported, the
    /// rest dead-stripped; nil exports everything.
    var maximumMemoryBytes: Int?
    var exports: [String]?
    /// For a value-only tool, compile against the portable Foundation
    /// modules. Retain the full SDK path to reject shadowed module names.
    var valueModuleDirectory: URL?
    /// Clang modules the SDK's Swift modules import (module map + headers).
    var clangModuleMaps: [URL] = []
    var clangIncludeDirectories: [URL] = []

    /// Frontend arguments that make the clang modules resolvable.
    var clangModuleArguments: [String] {
        clangModuleMaps.flatMap { ["-Xcc", "-fmodule-map-file=" + $0.fileSystemPath] }
            + clangIncludeDirectories.flatMap { ["-Xcc", "-I", "-Xcc", $0.fileSystemPath] }
    }

    /// The SDK whose manifest.json is in `root`.
    static func load(root: URL) throws -> CompilerSDK {
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw CompileError(diagnostics: "the Shaker SDK is missing (no manifest.json in \(root.path))")
        }
        guard let data = try? Data(contentsOf: manifestURL),
            let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let archiveList = manifest["archives"] as? [String]
        else { throw CompileError(diagnostics: "the Shaker SDK's manifest is unreadable") }
        let clang = (manifest["clang_modules"] as? [[String: Any]]) ?? []
        return CompilerSDK(
            root: root,
            moduleDirectory: root.appendingPathComponent("modules"),
            archives: archiveList.map { root.appendingPathComponent($0) },
            exports: manifest["exports"] as? [String],
            clangModuleMaps: clang.compactMap { ($0["modulemap"] as? String).map(root.appendingPathComponent) },
            clangIncludeDirectories: clang.compactMap { ($0["include"] as? String).map(root.appendingPathComponent) })
    }
}

enum CompilerDiagnostics {
    /// Trim only a diagnostic's leading source location. In a package build
    /// the caller supplies the exact snapshots, so an unrelated module with
    /// the same base name can't be attributed to a user's source.
    static func prettify(_ raw: String, staged: Set<String>? = nil) -> String {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let paths = staged.map { Set($0.map { $0.replacingOccurrences(of: "\\", with: "/") }) }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            // A drive letter may itself be followed by a colon.
            let location = #"^(?:[A-Za-z]:)?[/\\][^:\r\n]*\.swift(?=:[0-9]+:)"#
            guard let range = line.range(of: location, options: .regularExpression) else { return String(line) }
            let path = line[range].replacingOccurrences(of: "\\", with: "/")
            guard paths?.contains(path) ?? true, let name = path.split(separator: "/").last else { return String(line) }
            return String(name) + line[range.upperBound...]
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A compiler the app carries as files (the shaker_toolchain directory,
/// shared/compiler/toolchain.bzl): swift-frontend and wasm-ld, the macro
/// plugin server and plugins beside them, the wasm SDK's sysroot and static
/// stdlib under data/.
struct BundledToolchain {
    var frontend: String
    var linker: String
    var paths: CompilerArguments.Paths

    /// How a tool runs: its path, arguments and extra environment in; its
    /// exit status and what it wrote out.
    typealias Run = (_ tool: String, _ arguments: [String], _ environment: [String: String]) -> (status: Int32, output: String)

    /// The toolchain in `root`, if it is there. On the Mac and Linux it is
    /// the toolchain's own layout (toolchain.bzl assembles it); on Windows,
    /// whose swift.org toolchain keeps everything in usr\bin (the frontend
    /// finds its DLLs beside it), the frontend, wasm-ld, the plugin server,
    /// the macro plugins and their DLLs are all in usr/bin.
    static func at(_ root: URL) -> BundledToolchain? {
        let bin = root.appendingPathComponent("usr/bin")
        #if os(Windows)
        let frontend = bin.appendingPathComponent("swift-frontend.exe")
        let linker = bin.appendingPathComponent("wasm-ld.exe")
        let server = bin.appendingPathComponent("SwiftInProcPluginServer.dll")
        let plugins = ["ObservationMacros.dll", "SwiftMacros.dll"].map { bin.appendingPathComponent($0) }
        #else
        #if canImport(Darwin)
        let library = ".dylib"
        #else
        let library = ".so"
        #endif
        let frontend = bin.appendingPathComponent("swift-frontend")
        let linker = bin.appendingPathComponent("wasm-ld")
        let host = root.appendingPathComponent("usr/lib/swift/host")
        let server = host.appendingPathComponent("libSwiftInProcPluginServer" + library)
        let pluginDirectory = host.appendingPathComponent("plugins")
        let plugins = ((try? FileManager.default.contentsOfDirectory(atPath: pluginDirectory.path)) ?? [])
            .filter { $0.hasSuffix(library) }.sorted()
            .map { pluginDirectory.appendingPathComponent($0) }
        #endif
        guard FileManager.default.fileExists(atPath: frontend.path) else { return nil }
        return BundledToolchain(
            frontend: frontend.fileSystemPath,
            linker: linker.fileSystemPath,
            paths: CompilerArguments.Paths(
                wasiSDK: root.appendingPathComponent("data/WASI.sdk").fileSystemPath,
                swiftStatic: root.appendingPathComponent("data/swift_static").fileSystemPath,
                pluginServer: FileManager.default.fileExists(atPath: server.path) ? server.fileSystemPath : nil,
                plugins: plugins.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.fileSystemPath)))
    }

    /// Parse-only diagnostics of one file (the editor's syntax check).
    func parseCheck(file: URL, run: Run) -> String {
        run(frontend, CompilerArguments.parse(file: file.fileSystemPath), [:]).output
    }

    /// Returns Wasm for runnable products or the final module for a library build.
    func compile(files: [URL], libraries: [CompilerArguments.Library] = [], sdk: CompilerSDK,
                 temporaryRoot: URL? = nil, mode: CompilerArguments.Output = .reactor, run: Run) throws -> Data {
        try CompilerArguments.build(files: files, libraries: libraries, paths: paths, sdk: sdk,
                                    temporaryRoot: temporaryRoot, mode: mode) { tool, args, home in
            run(tool == .frontend ? frontend : linker, args, ["HOME": home])
        }
    }
}

extension CompilerArguments {
    enum Tool { case frontend, linker }

    /// Both the embedded and process-based compilers stage a closed set of
    /// inputs. The only new import directory belongs to this invocation.
    static func build(files: [URL], libraries: [Library], paths: Paths, sdk: CompilerSDK,
                      temporaryRoot: URL? = nil, mode: Output = .reactor, swift6: Bool = false,
                      invoke: (Tool, [String], String) -> (status: Int32, output: String)) throws -> Data {
        let work = (temporaryRoot ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("shaker-build-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let object = work.appendingPathComponent("UserApp.o")
        let wasm = work.appendingPathComponent("UserApp.wasm")
        let modules = work.appendingPathComponent("modules")
        var reserved: Set<String> = ["userapp", "swift", "builtin", "swiftononesupport", "_concurrency"]
        guard libraries.count <= 16 else { throw CompileError(diagnostics: "Build at most 16 local Swift libraries.") }
        let entry: Library
        let moduleCount: Int
        if case let .library(name) = mode {
            entry = Library(name: name, files: files)
            moduleCount = libraries.count + 1
        } else {
            entry = Library(name: "UserApp", files: files)
            moduleCount = libraries.count
        }
        let inputs = libraries + [entry]
        guard inputs.allSatisfy({ !$0.files.isEmpty }) else {
            throw CompileError(diagnostics: "Each Swift target needs at least one source file.")
        }
        for library in inputs.prefix(moduleCount) {
            let name = library.name
            guard name.utf8.count <= 128,
                  name.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil,
                  name != "_", reserved.insert(name.lowercased()).inserted,
                  !FileManager.default.fileExists(atPath: sdk.moduleDirectory.appendingPathComponent(name + ".swiftmodule").path)
            else { throw CompileError(diagnostics: "Choose unique local Swift module names that do not shadow SDK modules.") }
        }
        if moduleCount > 0 { try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: false) }

        var staged = Set<String>()
        func check(_ tool: Tool, _ arguments: [String]) throws {
            try Task.checkCancellation()
            let result = invoke(tool, arguments, work.fileSystemPath)
            guard result.status == 0 else {
                throw CompileError(diagnostics: CompilerDiagnostics.prettify(result.output, staged: staged))
            }
        }

        // The editor can autosave during a build. Snapshot every input
        // before the first frontend sees any source.
        var commands = [[String]]()
        var artifacts = [(object: URL, module: URL)]()
        for (index, module) in inputs.enumerated() {
            let directory = work.appendingPathComponent("sources-\(index)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let snapshots = try module.files.map { file in
                let copy = directory.appendingPathComponent(file.lastPathComponent)
                guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else {
                    throw CompileError(diagnostics: "could not stage \(file.lastPathComponent)")
                }
                let path = copy.fileSystemPath
                staged.insert(path)
                return path
            }
            let isLibrary = index < moduleCount
            let destination = isLibrary ? work.appendingPathComponent("library-\(index).o") : object
            var args = frontend(files: snapshots, object: destination.fileSystemPath,
                                moduleCache: work.appendingPathComponent("module-cache").fileSystemPath,
                                paths: paths, sdk: sdk, module: module.name,
                                mode: isLibrary ? .library(module.name) : mode, swift6: swift6)
            if moduleCount > 0 { args += ["-I", modules.fileSystemPath] }
            if isLibrary {
                let swiftmodule = modules.appendingPathComponent(module.name + ".swiftmodule")
                args += ["-emit-module-path", swiftmodule.fileSystemPath]
                artifacts.append((destination, swiftmodule))
            }
            commands.append(args)
        }
        for (index, arguments) in commands.enumerated() {
            try check(.frontend, arguments)
            guard index < artifacts.count else { continue }
            let artifact = artifacts[index]
            for url in [artifact.object, artifact.module] {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.fileSystemPath),
                      attributes[.type] as? FileAttributeType == .typeRegular,
                      let size = attributes[.size] as? NSNumber, size.uint64Value > 0 else {
                    throw CompileError(diagnostics: "Swift did not emit both an object and a module for " + inputs[index].name + ".")
                }
            }
        }
        if case .library = mode, let last = artifacts.last {
            try Task.checkCancellation()
            return try Data(contentsOf: last.module)
        }
        try check(.linker, link(object: object.fileSystemPath, output: wasm.fileSystemPath,
                                 paths: paths, sdk: sdk, libraries: artifacts.map { $0.object.fileSystemPath }, mode: mode))
        guard let bytes = try? Data(contentsOf: wasm), !bytes.isEmpty else {
            throw CompileError(diagnostics: "the link produced no reactor")
        }
        return bytes
    }
}
