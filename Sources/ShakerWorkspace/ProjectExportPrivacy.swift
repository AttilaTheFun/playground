import Foundation
#if canImport(ShakerMedia)
import ShakerMedia
#endif

extension ProjectExport {
    // The single-file host may reuse an earlier build after its temporary
    // directories are gone. Check the final bytes for either source stage
    // and for the snapshot directory passed to swift-frontend. Match the
    // generated name, never an eight-character ID on its own.
    static func checkWebsiteModule(_ wasm: Data) throws {
        try checkForPrivateMaterial(wasm, name: "app.wasm")
        for prefix in ["shaker-source-", "shaker-app-", "shaker-build-"] {
            let marker = Data(prefix.utf8)
            let length = prefix == "shaker-app-" ? 36 : 8
            var cursor = wasm.startIndex
            while let match = wasm.range(of: marker, in: cursor..<wasm.endIndex) {
                cursor = match.upperBound
                let bytes = wasm[cursor...].prefix(length)
                guard bytes.count == length else { break }
                let id = String(decoding: bytes, as: UTF8.self)
                if length == 36 ? UUID(uuidString: id) != nil : id.allSatisfy(\.isHexDigit) {
                    throw ProjectExportError.privateMaterial("app.wasm")
                }
            }
        }
    }

    // The primary boundary is the file list. Never serialize the library,
    // editor preferences, a security-scoped bookmark or a developer profile.
    // Additionally reject recognizable credentials in selected source files.
    private static let privateMarkers = [
        "/Users/", "/Volumes/", "/var/folders/", "/Applications/Xcode",
        "C:\\Users\\", "/tmp/shaker-", "/tmp/TemporaryDirectory.", "file:///Users/",
        "-----BEGIN PRIVATE KEY", "-----BEGIN RSA PRIVATE KEY", "-----BEGIN EC PRIVATE KEY",
        "-----BEGIN OPENSSH PRIVATE KEY", "-----BEGIN CERTIFICATE", "github_pat_", "ghp_",
        "xoxb-", "xoxp-", "com.apple.security.application-groups",
    ].map { Data($0.utf8) }
    private static let accessKeyPrefix = Data("AKIA".utf8)

    /// Adjacent BGR channels can spell the short prefix by coincidence.
    /// Only recognize that case in a canonical, metadata-free Shaker BMP.
    /// Keep rejecting identifier-like continuations, headers and ambiguous matches.
    private static func pixelMatchesOnly(_ data: Data, first: Range<Data.Index>) -> Bool {
        guard let image = try? RGBImage(bmp: data), image.bmp() == data else { return false }
        let pixels = image.width * 3
        let stride = (pixels + 3) & ~3
        var match = first
        while true {
            let start = match.lowerBound - data.startIndex - 54
            // The prefix and the next four bytes must be actual color channels
            // on one row. A plausible identifier continuation still blocks export.
            guard start >= 0, start % stride + accessKeyPrefix.count + 4 <= pixels,
                  data[match.upperBound...].prefix(4).contains(where: { byte in
                      !(48...57).contains(byte) && !(65...90).contains(byte) && !(97...122).contains(byte)
                  }) else { return false }
            guard let next = data.range(of: accessKeyPrefix, in: match.upperBound..<data.endIndex)
            else { return true }
            match = next
        }
    }

    public static func checkForPrivateMaterial(_ data: Data, name: String) throws {
        // Absolute base and explicit file hint avoid consulting the host's
        // current directory or filesystem when checking an archive entry.
        let path = URL(fileURLWithPath: "/" + name, isDirectory: false)
        let leaf = path.lastPathComponent
        let ext = path.pathExtension.lowercased()
        let blocked = ["pem", "key", "p12", "p8", "cer", "crt", "der", "pfx", "mobileprovision",
                       "provisionprofile", "bookmark", "keychain", "keystore", "jks", "entitlements"]
        let credentials = ["credentials", "secrets", "google-services", "googleservice-info",
                           "privatekey", "auth", "token", "bookmarks"]
        let stem = path.deletingPathExtension().lastPathComponent.lowercased()
        if blocked.contains(ext) || (ext != "swift" && credentials.contains(stem)) || leaf.hasPrefix(".env") {
            throw ProjectExportError.privateMaterial(leaf)
        }
        for marker in privateMarkers where data.range(of: marker) != nil {
            throw ProjectExportError.privateMaterial(leaf)
        }
        if let first = data.range(of: accessKeyPrefix), ext != "bmp" || !pixelMatchesOnly(data, first: first) {
            throw ProjectExportError.privateMaterial(leaf)
        }
        // Swift Foundation's wasm runtime includes this literal as a
        // path-normalization prefix, with no machine or directory attached.
        let prefix = Data("/private/var/".utf8), literal = Data("/private/var/automount/\0".utf8)
        var start = data.startIndex
        while let match = data.range(of: prefix, in: start..<data.endIndex) {
            guard ext == "wasm", data.starts(with: [0, 97, 115, 109]),
                  data[match.lowerBound...].starts(with: literal) else {
                throw ProjectExportError.privateMaterial(leaf)
            }
            start = match.lowerBound + literal.count
        }
        guard ["swift", "json", "yaml", "toml", "txt", "xml", "js", "mjs", "html", "md", "shaker", "resolved",
               "strings", "xcstrings", "gltf", "svg", "webmanifest", "map", "css", "csv", "c", "h", "m", "mm",
               "cpp", "hpp", "modulemap", "metal", "wgsl"].contains(ext),
              let text = String(data: data, encoding: .utf8) else { return }
        let key = #"(?:(?:api|private|access)[_-]?key|(?:client[_-]?)?secret|password|(?:(?:api|access|refresh|auth)[_-]?)?token|authorization|bookmark(?:Data)?)"#
        // A quoted JSON or dictionary field needs a structural delimiter.
        // The DOM renderer also uses the expression ? "password" : "text".
        let field = #"(?:(?:^|[{\[,])\s*["']"# + key + #"["']|(?<![\w"'])"# + key + ")"
        let value = #"\s*(?::\s*String\??\s*)?[:=]\s*#?["'][^"'\s]{4,}"#
        let location = #"https?://[^/\s"'@]+@|/home/(?!app\b)[A-Za-z0-9_-]+/|/tmp/(?!iso-import\b)[A-Za-z0-9_-]+/"#
        let query = #"[?&]"# + key + #"=[a-z0-9+/_.-]{4,}|\bbearer\s+[a-z0-9_.-]{12,}"#
        let pattern = "(?im)" + field + value + "|" + location + "|" + query
        guard text.range(of: pattern, options: .regularExpression) == nil else {
            throw ProjectExportError.privateMaterial(leaf)
        }
        if ext == "swift", stem == "package" || stem.hasPrefix("package@swift-"),
           text.range(of: #"\bpath\s*:\s*#?"(?:/|~/|[a-zA-Z]:\\)"#, options: .regularExpression) != nil {
            throw ProjectExportError.privateMaterial(leaf)
        }
    }
}
