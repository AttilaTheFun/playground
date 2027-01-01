import Foundation

/// The same bounded in-memory graph as BrowserProgram, built with the
/// frontend and linker carried in the APK. No manifest path or argument
/// crosses into the toolchain.
struct AndroidCompiler {
    struct Configuration: Decodable {
        let work: String
        let sdk: String
        let sysroot: String
        let resourceDir: String
        var server: String?
        let plugins: [String]
    }

    struct Artifact: Encodable {
        let name: String
        let object: Data
        let module: Data
    }

    struct Library: Encodable {
        let object: Data
        let module: Data
        let dependencies: [Artifact]
    }

    enum Product {
        case application
        case library(Library)
        case command(Data, [[String: Data]])
    }

    private static let invalid = CompileError(diagnostics: "The Swift target is invalid or too large.")
    let configuration: Configuration

    /// Inputs from a single-module product can be a simple array. A graph
    /// pairs each source interval with one module and its declared assets.
    static func graph(_ source: String, library: String?, main: Int32?) throws -> BrowserProgram.Snapshot {
        guard source.utf8.count <= 32 * 1024 * 1024, library == nil || main == nil else { throw invalid }
        let bytes = Data(source.utf8)
        let graph: BrowserProgram.Snapshot
        if let files = try? JSONDecoder().decode([String].self, from: bytes) {
            graph = .init(files: files, modules: [.init(name: library ?? "UserApp", count: files.count)])
        } else {
            graph = try JSONDecoder().decode(BrowserProgram.Snapshot.self, from: bytes)
        }
        guard (1...256).contains(graph.files.count), (1...8).contains(graph.modules.count),
              graph.files.reduce(0, { $0 + $1.utf8.count }) <= 5 * 1024 * 1024,
              let last = graph.modules.last, library == nil || last.name == library
        else { throw invalid }
        var total = 0
        var names: Set<String> = ["_", "swift", "builtin", "swiftononesupport", "_concurrency"]
        for module in graph.modules {
            guard BrowserProgram.moduleName(module.name), names.insert(module.name.lowercased()).inserted,
                  (1...graph.files.count).contains(module.count),
                  module.sdk.count <= 16, module.sdk.allSatisfy(BrowserProgram.moduleName)
            else { throw invalid }
            total += module.count
        }
        guard total == graph.files.count else { throw invalid }
        if let main, main != -1, !(total - last.count ..< total).contains(Int(main)) { throw invalid }
        return graph
    }

    static func bundles(_ graph: BrowserProgram.Snapshot) throws -> [[String: Data]] {
        var remaining = 2 * 1024 * 1024, count = 128
        return try graph.modules.map { module in
            var files = [String: Data]()
            var paths = Set<String>()
            for entry in module.resources {
                let key = entry.path.lowercased()
                guard count > 0, entry.path.utf8.count <= 1024,
                      !entry.path.utf8.contains(where: { $0 < 32 || $0 == 92 }),
                      entry.path.split(separator: "/", omittingEmptySubsequences: false)
                        .allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
                      !paths.contains(where: { key.hasPrefix($0 + "/") || $0.hasPrefix(key + "/") }),
                      paths.insert(key).inserted, entry.data.utf8.count <= (remaining + 2) / 3 * 4,
                      let bytes = Data(base64Encoded: entry.data), bytes.count <= remaining
                else { throw invalid }
                count -= 1
                remaining -= bytes.count
                files[entry.path] = bytes
            }
            return files
        }
    }

    nonisolated(nonsending) func build(_ source: String, library: String? = nil, main: Int32? = nil,
               invoke: (String, Bool, [String]) async throws -> String,
               publish: (String) async throws -> Void) async throws -> Product {
        let graph = try Self.graph(source, library: library, main: main)
        let bundles = try Self.bundles(graph)
        let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: configuration.sdk))
        let paths = CompilerArguments.Paths(wasiSDK: configuration.sysroot, swiftStatic: configuration.resourceDir,
                                            pluginServer: configuration.server, plugins: configuration.plugins)
        let id = UUID().uuidString
        let work = URL(fileURLWithPath: configuration.work).appendingPathComponent("package-" + id)
        let modules = work.appendingPathComponent("modules")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: false)
        func hasModule(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: sdk.moduleDirectory.appendingPathComponent(name + ".swiftmodule").path)
        }
        nonisolated(nonsending) func check(_ link: Bool, _ arguments: [String]) async throws {
            try Task.checkCancellation()
            let failure = try await invoke(id, link, arguments)
            guard failure.isEmpty else { throw CompileError(diagnostics: failure) }
        }
        var outputBudget = library == nil ? 64 * 1024 * 1024 : 8 * 1024 * 1024
        func read(_ file: URL) throws -> Data {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard let size = (attributes[.size] as? NSNumber)?.intValue,
                  size > 0, size <= outputBudget else { throw Self.invalid }
            outputBudget -= size
            return try Data(contentsOf: file)
        }

        var start = 0
        var objects = [String]()
        var dependencies = [Artifact]()
        for (index, module) in graph.modules.enumerated() {
            guard !hasModule(module.name) else {
                throw CompileError(diagnostics: "The target name \(module.name) is already used in the SDK.")
            }
            for name in module.sdk where !hasModule(name) {
                throw CompileError(diagnostics: "This Android SDK does not include \(name).")
            }
            let entry = index == graph.modules.count - 1
            let mode: CompilerArguments.Output
            if entry, let main { mode = .command(topLevel: main >= 0) }
            else if entry, let library { mode = .library(library) }
            else { mode = .reactor }

            func write(_ text: String, _ name: String) throws -> String {
                let file = work.appendingPathComponent(name)
                try Data(text.utf8).write(to: file)
                return file.path
            }
            var files = try (start ..< start + module.count).map { slot in
                try write(graph.files[slot], Int32(slot) == main ? "main.swift" : "File\(slot).swift")
            }
            start += module.count
            if !bundles[index].isEmpty {
                let accessor = ResourceAccessor.source(files: bundles[index], index: index, command: main != nil)
                files.append(try write(accessor, "Resources\(index).swift"))
            }
            let object = work.appendingPathComponent("Module\(index).o")
            let definition = modules.appendingPathComponent(module.name + ".swiftmodule")
            var arguments = CompilerArguments.frontend(
                files: files, object: object.path, moduleCache: work.appendingPathComponent("module-cache").path,
                paths: paths, sdk: sdk, module: module.name, mode: mode)
            if index > 0 { arguments += ["-I", modules.path] }
            if !entry || library != nil { arguments += ["-emit-module-path", definition.path] }
            try await check(false, arguments)
            if library != nil {
                let artifact = try Artifact(name: module.name, object: read(object), module: read(definition))
                if entry {
                    return .library(Library(object: artifact.object, module: artifact.module, dependencies: dependencies))
                }
                dependencies.append(artifact)
            }
            if !entry { objects.append(object.path); continue }
            let wasm = work.appendingPathComponent("UserApp.wasm")
            try await check(true, CompilerArguments.link(object: object.path, output: wasm.path,
                                                         paths: paths, sdk: sdk, libraries: objects, mode: mode))
            if main != nil { return .command(try read(wasm), bundles) }
            try await publish(id)
            return .application
        }
        throw Self.invalid
    }
}
