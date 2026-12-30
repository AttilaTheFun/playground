import Foundation

/// Embed the installed Examples manifest verbatim. It has a released Shaker
/// dependency, and contains just the products copied into this directory.
@main struct StarterPackage {
    enum Failure: Error { case missingManifest, invalidSource(String) }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else { throw Failure.missingManifest }
        var entries = [String: String]()
        for source in arguments.dropFirst(2) {
            let path: String
            if source == "Examples/StarterPackage.swift.fixture" {
                path = "Package.swift"
            } else {
                guard source.hasPrefix("Examples/"), source.hasSuffix(".swift"),
                      !source.contains("..") else { throw Failure.invalidSource(source) }
                path = String(source.dropFirst("Examples/".count))
            }
            guard entries[path] == nil else { throw Failure.invalidSource(source) }
            entries[path] = try String(contentsOfFile: source, encoding: .utf8)
        }
        guard entries["Package.swift"]?.isEmpty == false else { throw Failure.missingManifest }

        var lines = ["#if canImport(ShakerWorkspace)", "enum StarterPackage {",
                     "    static let files: [String: String] = ["]
        for path in entries.keys.sorted() {
            guard let source = entries[path] else { throw Failure.invalidSource(path) }
            lines.append("        \(String(reflecting: path)): \(String(reflecting: source)),")
        }
        lines += ["    ]", "}", "#endif", ""]
        try lines.joined(separator: "\n").write(toFile: arguments[1], atomically: false, encoding: .utf8)
    }
}
