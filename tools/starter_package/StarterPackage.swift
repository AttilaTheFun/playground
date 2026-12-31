import Foundation
import ShakerWorkspace

/// Keep the checkout's standalone apps and source player intact. Install
/// one ordinary SwiftPM directory with Sources and Tests for both products.
@main struct StarterPackage {
    enum Failure: Error { case missingManifest, invalidSource(String) }

    static func destination(_ source: String) throws -> String {
        if source == "Examples/StarterPackage.swift.fixture" { return "Package.swift" }
        if source == "Examples/Slalom/Main.swift" { return "Sources/Slalom/Course.swift" }
        let parts = source.components(separatedBy: "/")
        guard parts.count == 5, parts[0] == "Examples",
              ["ReadingRoom", "Slalom"].contains(parts[1]),
              parts[4].hasSuffix(".swift"), !source.contains("..") else {
            throw Failure.invalidSource(source)
        }
        switch parts[2] {
        case "Sources": return "Sources/\(parts[1])/\(parts[4])"
        case "Tests": return "Tests/\(parts[3])/\(parts[4])"
        default: throw Failure.invalidSource(source)
        }
    }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else { throw Failure.missingManifest }
        var entries = [String: String]()
        for source in arguments.dropFirst(2) {
            let path = try destination(source)
            guard entries[path] == nil else { throw Failure.invalidSource(source) }
            var text = try String(contentsOfFile: source, encoding: .utf8)
            // Only the repository's Bazel app links SlalomGame separately.
            // The installed package puts the scene and app in one target.
            if source == "Examples/Slalom/Sources/Slalom/SlalomApp.swift" {
                let header = "#if canImport(SwiftUI)\n#if !SWIFT_PACKAGE && canImport(SlalomGame)\nimport SlalomGame\n#endif\n"
                guard text.hasPrefix(header) else { throw Failure.invalidSource(source) }
                text = "#if canImport(SwiftUI)\n" + text.dropFirst(header.count)
            }
            entries[path] = text
        }
        guard let manifest = entries["Package.swift"], manifest.contains("__SHAKER_URL__"),
              manifest.contains("__SHAKER_VERSION__") else { throw Failure.missingManifest }
        entries["Package.swift"] = manifest
            .replacingOccurrences(of: "__SHAKER_URL__", with: OrbitExample.shakerURL)
            .replacingOccurrences(of: "__SHAKER_VERSION__", with: OrbitExample.shakerVersion)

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
