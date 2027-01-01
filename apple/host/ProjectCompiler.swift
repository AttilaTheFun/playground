#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace

/// Swift source is the input to the bundled Wasm toolchain. No build is
/// run inside the checkout, and the guest never receives its location.
enum ProjectCompiler {
    struct Problem: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    enum Product: Sendable {
        case library
        case application(Data)
        case command(Data)
    }

    /// GUI-only callers include website export and the desktop preview host.
    static func build(_ program: ProjectProgram) throws -> Data {
        guard try program.output() == .application else {
            throw Problem(message: "Choose a SwiftUI application for this action.")
        }
        return try build(program, as: .application)
    }

    static func compileProduct(_ program: ProjectProgram) throws -> Product {
        let output = try program.output()
        let bytes = try build(program, as: output)
        switch output {
        case .library: return .library
        case .application: return .application(bytes)
        case .command: return .command(bytes)
        }
    }

    private static func build(_ program: ProjectProgram, as output: ProjectProgram.Output) throws -> Data {
        let sources = try program.sources.mapValues {
            try ProjectPreview.application(String(decoding: $0, as: UTF8.self))
        }
        let bytes = try compile(sources, for: program, output: output)
        try program.validate()
        return bytes
    }

    static func preview(_ program: ProjectProgram, index: Int) throws -> Data {
        let bytes = try compile(program.previewSources(index: index), for: program)
        try program.validate()
        return bytes
    }

    private static func compile(_ sources: [String: String], for program: ProjectProgram,
                                output: ProjectProgram.Output = .application) throws -> Data {
        var main: String?
        let mode: CompilerArguments.Output
        let accessors: [String: String]
        switch output {
        case .command(let path):
            main = path
            mode = .command(topLevel: path != nil)
            accessors = program.commandAccessors
        case .library:
            mode = .library(program.entryModule)
            accessors = program.resourceAccessors
        case .application:
            mode = .reactor
            accessors = program.resourceAccessors
        }
        let files = FileManager.default
        let staging = files.temporaryDirectory.appendingPathComponent("shaker-app-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        var names = [String: String]()
        var urls = [String: URL]()
        for (index, path) in sources.keys.sorted().enumerated() {
            try Task.checkCancellation()
            guard let source = sources[path] else { throw ProjectProgram.Issue.changed }
            try ProjectExportInput.validateWasmSource(source)
            // Assigned names keep compiler arguments independent of paths
            // supplied by the project, even with duplicate base names.
            let name = main == path ? "main.swift" : "ShakerInput\(index).swift"
            let url = staging.appendingPathComponent(name)
            try Data(source.utf8).write(to: url, options: .withoutOverwriting)
            names[name] = path
            urls[path] = url
        }
        do {
            func resources(_ name: String, index: Int) throws -> [URL] {
                guard let source = accessors[name] else { return [] }
                let url = staging.appendingPathComponent("ShakerBundle\(index).swift")
                try Data(source.utf8).write(to: url, options: .withoutOverwriting)
                return [url]
            }
            let inputs = try program.libraries.enumerated().map { index, library in
                let files = try library.sources.map { path in
                    guard let url = urls.removeValue(forKey: path) else { throw ProjectProgram.Issue.changed }
                    return url
                }
                return try CompilerArguments.Library(name: library.name, files: files + resources(library.name, index: index))
            }
            let entry = try urls.keys.sorted().compactMap { urls[$0] } + resources(program.entryModule, index: inputs.count)
            let bytes = try ToolchainCompiler.compile(files: entry, libraries: inputs, mode: mode)
            try Task.checkCancellation()
            return bytes
        } catch let error as CompileError {
            throw Problem(message: ProjectExportInput.diagnostics(error.diagnostics, paths: names))
        }
    }
}
#endif
