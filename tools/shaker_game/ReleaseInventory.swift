import ArgumentParser
import Foundation

/// Review the GNU tar.gz produced by package_site.sh. No member is
/// materialized on disk, so later entries cannot overwrite earlier ones.
struct ReleaseInventory {
    static let game = Set("""
        FTLS-LICENSE.txt IsomerThirdPartyNotices.txt LICENSE OrbitCredits.txt Swift-LICENSE.txt
        SwiftPreview.js ViewportHost.js WASI-LICENSES.txt app.wasm app_bridge.js assets/OrbitSource.json
        compiler.js fonts/fonts.json ftls.wasm hot_host.js index.html runtime/boot.js
        runtime/bundle_provider.js runtime/dom_core.js runtime/dom_renderer.js runtime/file_system.js
        runtime/flat_tree.js runtime/fonts.js runtime/haptics.js runtime/imported_files.js
        runtime/isomer_metal_webgpu.js runtime/location.js runtime/map_surface.js runtime/network.js
        runtime/platform_services.js runtime/raster.js runtime/react_embed.js runtime/render_style.js
        runtime/session_host.js runtime/session_messages.js runtime/shake.js runtime/split_module.js
        runtime/symbols.js swift_ffi_runtime.js swift_ffi_thread.js webview.html worker.js
        """.split(whereSeparator: \.isWhitespace).map { "orbit/" + String($0) }).union(["examples/orbit/index.html"])

    // The approved Orbit screenshot is required alongside the icons and
    // splash illustrations. No other capture may take its place.
    static let screenshot = "assets/orbit.webp"
    static let approved = File(size: 115_840, digest: "9e5862ad90f7667aaabe262e05d43496540caca6d638ed82678932e4cd3d5cfc")
    private static let pictures = [
        "assets/Shaker-1024.png": "5eba9bd4f92e60e8755c4f83ce4bc5adedb75684685e6f3bada76d157aaf61b8",
        "app/assets/Shaker-1024.png": "5eba9bd4f92e60e8755c4f83ce4bc5adedb75684685e6f3bada76d157aaf61b8",
        "assets/eclipse.webp": "ca19e2bb37b23bf25c35cb22e7fc5e29b294852cf6fdacde0d02109018560799",
        "assets/meridian.webp": "4ed27cd9677a0f467237b5248bfc3653e58c8a927e466391b9833e2d55ef333e",
        "assets/projects.webp": "fc83d62f78c6d734dd466d3681f352a3d652d5a4a0e9c8af3bb1bf435dcee68d",
        "assets/studio.webp": "464047fda80a7fa6f78de8f515a79d52968ed91703899c44e294119e9883ad17",
    ]

    private struct Member {
        let path: String
        let size: Int
    }

    struct File: Equatable {
        let size: Int
        let digest: String
        var fields: String { "\(size)\t\(digest)" }
    }

    private let files: [String: File]

    var site: String { rows(files) }
    var orbit: String { rows(files.filter { Self.game.contains($0.key) }) }

    private func rows(_ entries: [String: File]) -> String {
        entries.map { "\($0.key)\t\($0.value.fields)\n" }.sorted().joined()
    }

    /// The full site TSV can serve unchanged as the next release's baseline.
    func changes(since baseline: String) throws -> (summary: String, table: String) {
        guard baseline.utf8.count > 1, baseline.hasSuffix("\n") else {
            throw ValidationError("Expected a nonempty, newline-terminated site inventory.")
        }
        var old = [String: File](), seen = Set<String>()
        var previous = "", oldBytes = 0
        for line in baseline.dropLast().split(separator: "\n", omittingEmptySubsequences: false) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3, let size = Int(fields[1]), size >= 0, fields[1] == String(size),
                  size <= Int.max - oldBytes, fields[2].utf8.count == 64,
                  fields[2].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw ValidationError("Invalid site inventory row \(old.count + 1).") }
            let path = String(fields[0])
            guard Self.validPath(path), path > previous, seen.insert(path.lowercased()).inserted
            else { throw ValidationError("Unsafe, duplicate or unsorted site path on row \(old.count + 1).") }
            old[path] = File(size: size, digest: String(fields[2]))
            previous = path
            oldBytes += size
        }

        var table = "Path\tChange\tOld bytes\tOld SHA-256\tNew bytes\tNew SHA-256\n"
        var added = 0, removed = 0, changed = 0
        let absent = "-\t-"
        for path in Set(old.keys).union(files.keys).sorted() {
            let before = old[path], after = files[path]
            guard before != after else { continue }
            let change: String
            if before == nil { change = "added"; added += 1 }
            else if after == nil { change = "removed"; removed += 1 }
            else { change = "changed"; changed += 1 }
            table += "\(path)\t\(change)\t\(before?.fields ?? absent)\t\(after?.fields ?? absent)\n"
        }
        let bytes = files.values.reduce(0) { $0 + $1.size }
        let summary = "\(old.count) files (\(oldBytes) bytes) → \(files.count) files (\(bytes) bytes). " +
            "\(added) added, \(removed) removed, \(changed) changed, \(files.count - added - changed) unchanged."
        return (summary, table)
    }

    // The command always uses the reviewed image. Small test archives
    // substitute a known three-byte fixture without shipping another image.
    static func check(archive: URL, manifest: String, image: File = approved) throws -> Self {
        let type = try FileManager.default.attributesOfItem(atPath: archive.path)[.type] as? FileAttributeType
        guard type == .typeRegular else { throw ValidationError("Expected a regular site archive.") }
        var old = [String: String]()
        for line in manifest.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count == 2, fields[0].count == 64, old[String(fields[1])] == nil
            else { throw ValidationError("Invalid pages.sha256 entry \(line).") }
            old[String(fields[1])] = String(fields[0])
        }
        guard old.count == 16, old.keys.filter({ $0.hasPrefix("play/") }).count == 13,
              old.keys.filter({ $0.hasPrefix("runtime/ftls/") }).count == 3
        else { throw ValidationError("Expected the reviewed pages.sha256.") }
        let members = try list(archive, expected: game.union(old.keys).union([screenshot]))
        var files = [String: File]()
        // GNU tar -O concatenates regular members in archive order. Read
        // precisely the sizes listed above, including files outside Orbit.
        try tar(archive, ["--extract", "--to-stdout"]) { stream in
            for member in members {
                let path = member.path
                var data = Data()
                while data.count < member.size {
                    guard let part = try stream.read(upToCount: min(1 << 20, member.size - data.count)),
                          !part.isEmpty else { throw ValidationError("Incomplete member \(path).") }
                    data.append(part)
                }
                let file = File(size: data.count, digest: try sha256(data))
                if path == screenshot {
                    guard file == image else { throw ValidationError("Changed release file \(path).") }
                } else if let expected = old[path] ?? pictures[path] {
                    guard file.digest == expected else { throw ValidationError("Changed release file \(path).") }
                } else {
                    try checkContent(data, path: path)
                }
                files[path] = file
            }
        }
        return Self(files: files)
    }

    // Both sides reach the job summary. Keep the same unambiguous ASCII
    // paths for the archived site and for files removed since publication.
    private static func validPath(_ path: String) -> Bool {
        !path.isEmpty && path.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".."
            }
    }

    private static func list(_ archive: URL, expected: Set<String>) throws -> [Member] {
        let listing = try tar(archive, ["--list", "--verbose", "--numeric-owner", "--quoting-style=escape",
                                        "--quote-chars= ", "--absolute-names"]) { try $0.readToEnd() ?? Data() }
        var members = [Member](), seen = Set<String>()
        // C locale, numeric owner and the site's simple paths make the six
        // fields unambiguous. Reject links and escaped or aliased paths.
        for line in String(decoding: listing, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ")
            let directory = line.first == "d"
            guard fields.count == 6, directory || line.first == "-", let size = Int(fields[2]), size >= 0,
                  !directory || size == 0 else { throw ValidationError("Unexpected archive entry \(line).") }
            var path = String(fields[5])
            if path.hasPrefix("./") { path.removeFirst(2) }
            if directory && path.hasSuffix("/") { path.removeLast() }
            if directory && path.isEmpty && fields[5] == "./" { path = "." }
            guard (directory && path == ".") || validPath(path),
                  seen.insert(path.lowercased()).inserted
            else { throw ValidationError("Unsafe or duplicate archive path \(path).") }
            let key = path.lowercased()
            let protected = ["orbit", "examples/orbit", "play", "runtime/ftls"].contains {
                key == $0 || key.hasPrefix($0 + "/")
            }
            if protected {
                guard directory ? expected.contains(where: { $0.hasPrefix(path + "/") }) : expected.contains(path)
                else { throw ValidationError("Unexpected site entry \(path).") }
            } else if !directory && path != screenshot && pictures[path] == nil {
                let suffix = (path as NSString).pathExtension
                let compressed = suffix == "gz" && (path.hasPrefix("app/toolchain/") || path.hasPrefix("app/prebuilt/"))
                let excluded = ["screenshot", "movie", "replay", "flight", "recording", "gallery", "capture"]
                guard compressed || path == ".nojekyll" || path == "view/player.zip" ||
                        ["js", "html", "css", "wasm", "json", "swift", "txt"].contains(suffix),
                      !excluded.contains(where: { key.contains($0) })
                else { throw ValidationError("Unexpected release asset \(path).") }
            }
            if !directory { members.append(Member(path: path, size: size)) }
        }
        if let absent = expected.subtracting(members.map(\.path)).sorted().first {
            throw ValidationError("Missing \(absent).")
        }
        return members
    }

    private static func checkContent(_ data: Data, path: String) throws {
        // Also catch renamed captures, plain or packed .orbit JSON, and the
        // same JSON after a saved profile's newline-delimited header.
        let signatures: [[UInt8]] = [
            [0x89, 0x50, 0x4e, 0x47], [0xff, 0xd8, 0xff], [0x1a, 0x45, 0xdf, 0xa3], // PNG, JPEG, WebM
            Array("GIF8".utf8), Array("RIFF".utf8),
        ]
        let atoms = ["ftyp", "moov", "wide", "mdat"]
        guard !signatures.contains(where: { data.starts(with: $0) }),
              !atoms.contains(where: { data.dropFirst(4).starts(with: $0.utf8) })
        else { throw ValidationError("Media found at \(path).") }
        if data.starts(with: [0, 97, 115, 109]) || data.starts(with: [31, 139]) || data.starts(with: [80, 75, 3, 4]) { return }
        if data.range(of: Data("\"tickRate\"".utf8)) != nil && data.range(of: Data("\"controls\"".utf8)) != nil {
            throw ValidationError("Flight found at \(path).")
        }
        if data.range(of: Data("#take1.".utf8)) != nil,
           String(decoding: data, as: UTF8.self).range(of: #"#take1\.[A-Za-z0-9_-]+=*\.[0-9]+"#,
                                                      options: .regularExpression) != nil {
            throw ValidationError("Replay link found at \(path).")
        }
    }

    private static func tar<T>(_ archive: URL, _ options: [String], read: (FileHandle) throws -> T) throws -> T {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        task.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        task.arguments = options + ["--ignore-zeros", "--gzip", "--file", archive.path]
        task.standardOutput = output
        try task.run()
        let stream = output.fileHandleForReading
        do {
            let result = try read(stream)
            guard (try stream.read(upToCount: 1) ?? Data()).isEmpty else { throw ValidationError("Unexpected member data.") }
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw ValidationError("Could not read \(archive.path).") }
            return result
        } catch {
            try? stream.close()
            task.waitUntilExit()
            throw error
        }
    }

    private static func sha256(_ data: Data) throws -> String {
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        task.standardInput = input
        task.standardOutput = output
        try task.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        let digest = output.fileHandleForReading.readDataToEndOfFile().prefix(64)
        task.waitUntilExit()
        guard task.terminationStatus == 0, digest.count == 64 else { throw ValidationError("SHA-256 failed.") }
        return String(decoding: digest, as: UTF8.self)
    }
}
