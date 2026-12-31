#if canImport(ShakerWorkspace) && canImport(Orbit)
import Foundation
import ShakerWorkspace

/// Swift source is the input to the bundled Wasm toolchain. No build is
/// run inside the checkout, and the guest never receives its location.
enum ProjectCompiler {
    struct Problem: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func build(_ program: ProjectProgram) throws -> Data {
        let sources = try program.sources.mapValues {
            try ProjectPreview.application(String(decoding: $0, as: UTF8.self))
        }
        let bytes = try compile(sources)
        try program.validate()
        return bytes
    }

    static func preview(_ program: ProjectProgram, path: String, index: Int) throws -> Data {
        guard let selected = program.sources[path] else { throw ProjectProgram.Issue.changed }
        let previews = try ProjectPreview.previews(String(decoding: selected, as: UTF8.self))
        guard previews.indices.contains(index) else { throw Problem(message: "Choose a SwiftUI preview.") }
        var sources = [path: previews[index].source]
        for (name, data) in program.sources where name != path {
            sources[name] = try ProjectPreview.declarations(String(decoding: data, as: UTF8.self))
        }
        let bytes = try compile(sources)
        try program.validate()
        return bytes
    }

    private static func compile(_ sources: [String: String]) throws -> Data {
        let files = FileManager.default
        let staging = files.temporaryDirectory.appendingPathComponent("shaker-app-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        var names = [(String, String)]()
        var urls = [URL]()
        for (index, path) in sources.keys.sorted().enumerated() {
            try Task.checkCancellation()
            guard let source = sources[path] else { throw ProjectProgram.Issue.changed }
            try ProjectExportInput.validateWasmSource(source)
            // Assigned names keep compiler arguments independent of paths
            // supplied by the project, even with duplicate base names.
            let name = "ShakerInput\(index).swift"
            let url = staging.appendingPathComponent(name)
            try Data(source.utf8).write(to: url, options: .withoutOverwriting)
            names.append((name, path))
            urls.append(url)
        }
        do {
            let bytes = try ToolchainCompiler.compile(files: urls)
            try Task.checkCancellation()
            return bytes
        } catch let error as CompileError {
            var message = error.diagnostics
            for (input, path) in names { message = message.replacingOccurrences(of: input, with: path) }
            throw Problem(message: message)
        }
    }
}
#endif
