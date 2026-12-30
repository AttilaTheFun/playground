import ArgumentParser
import Foundation

/// Only embed the files explicitly passed by Bazel. Keep paths relative to the workspace.
@main
struct SourceCatalog: ParsableCommand {
    @Argument var output: String
    @Argument var inputs: [String]

    func run() throws {
        var entries = Set<String>()
        var catalog = "enum ExampleSources {\n    static let files: [String: String] = [\n"
        for path in inputs.sorted() {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.hasSuffix(".swift"), !parts.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }),
                entries.insert(path).inserted
            else { throw ValidationError("Expected a unique project-relative Swift path, got \(path)") }
            let source = try String(contentsOfFile: path, encoding: .utf8)
            // Quote as Swift literals, including embedded interpolation and multiline delimiters.
            catalog += "        \(String(reflecting: path)): \(String(reflecting: source)),\n"
        }
        catalog += "    ]\n}\n"
        try catalog.write(toFile: output, atomically: false, encoding: .utf8)
    }
}
