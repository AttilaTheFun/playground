import Foundation
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// Compare the distribution's stored ZIP with the reviewed checkout. Only
/// stage verified Swift sources and a generated dependency-free manifest.
enum MacPackages {
    static let modules = [
        "Game2048": ["App.swift", "Game2048.swift"],
        "Pokedex": ["App.swift", "Models.swift", "PokedexScreen.swift"],
    ]

    static func stage(shipped: URL, checkout: URL, document: URL, module: String) throws -> [String: Data] {
        guard let names = modules[module] else { throw ReviewFailure("Unknown review module") }
        let zip = try ReviewFiles.data(shipped.deletingLastPathComponent(), shipped.lastPathComponent)
        let files = try ProjectArchive.files(in: zip)
        var original = [String: Data]()
        for name in names {
            let path = "Sources/\(module)/\(name)"
            let expected = try ReviewFiles.data(checkout, path)
            guard !expected.isEmpty, files[path] == expected else {
                throw ReviewFailure("The Mac package does not match the reviewed source at \(path)")
            }
            original[path] = expected
        }
        original["Package.swift"] = Data("""
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(module)",
            platforms: [.macOS(.v15)],
            products: [.executable(name: "\(module)", targets: ["\(module)"])],
            targets: [.executableTarget(name: "\(module)")]
        )

        """.utf8)
        original["Editor.swift"] = Data("""
        import ShakerEditorDescription

        let editors = EditorConfiguration(editors: [.source], navigator: .files)

        """.utf8)
        try ReviewFiles.directory(document)
        try ReviewFiles.directory(document.appendingPathComponent("Sources"))
        try ReviewFiles.directory(document.appendingPathComponent("Sources/\(module)"))
        for (path, bytes) in original {
            try bytes.write(to: document.appendingPathComponent(path), options: .withoutOverwriting)
        }
        try verify(document: document, original: original)
        return original
    }

    /// Traverse only the tiny generated document. Reject new or missing files,
    /// links, special files and unexpected directories before building anything.
    static func verify(document: URL, original: [String: Data]) throws {
        guard !original.isEmpty else { throw ReviewFailure("Missing review receipt") }
        func check(_ root: URL, prefix: String) throws {
            guard try ReviewFiles.type(root) == .typeDirectory else { throw ReviewFailure("Unexpected link or file") }
            let expected = Set(original.keys.filter { $0.hasPrefix(prefix) }.compactMap {
                $0.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
            })
            let names = try ReviewFiles.manager.contentsOfDirectory(atPath: root.path)
            guard names.count == expected.count, Set(names) == expected else {
                throw ReviewFailure("A Mac review document gained or lost files")
            }
            for name in names {
                let path = prefix + name
                if let bytes = original[path] {
                    guard try ReviewFiles.data(document, path, limit: bytes.count) == bytes else {
                        throw ReviewFailure("Opening the document changed \(path)")
                    }
                } else {
                    try check(root.appendingPathComponent(name), prefix: path + "/")
                }
            }
        }
        try check(document, prefix: "")
    }
}
