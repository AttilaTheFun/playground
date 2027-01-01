import Foundation

/// Swift source for one module's validated, target-relative resources.
/// The index is the module's position in dependency-first build order.
public enum ResourceAccessor {
    /// Both names and bytes become base64 literals. A quote or interpolation
    /// in a resource name can never introduce Swift code into the build.
    public static func source(files: [String: Data], index: Int, command: Bool = false) -> String {
        if command {
            // CommandInterpreter preopens the read-only bundle in its private
            // memory filesystem. The guest cannot create or overwrite files.
            return """
            import Foundation
            extension Bundle {
                static let module = Bundle(path: "/tmp/shaker-bundle-\(index)")!
            }
            """
        }
        let entries = files.sorted { $0.key < $1.key }.map { path, data in
            "(\"\(Data(path.utf8).base64EncodedString())\", \"\(data.base64EncodedString())\")"
        }
        return """
        import Foundation
        extension Bundle {
            static let module: Bundle = {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("bundle-\(index)-" + UUID().uuidString, isDirectory: true)
                let entries: [(String, String)] = [\(entries.joined(separator: ",\n"))]
                do {
                    for (key, value) in entries {
                        let path = String(decoding: Data(base64Encoded: key)!, as: UTF8.self)
                        let file = root.appendingPathComponent(path)
                        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        try Data(base64Encoded: value)!.write(to: file)
                    }
                } catch { fatalError("Could not prepare the preview resources.") }
                return Bundle(url: root)!
            }()
        }
        """
    }
}
