import ArgumentParser
import Foundation

/// Review the GNU tar.gz produced by package_site.sh. No member is
/// materialized on disk, so later entries cannot overwrite earlier ones.
struct ReleaseInventory {
    static let required: Set<String> = [
        "index.html", "quick-start/index.html", "app/index.html", "app/assets/Examples.zip",
        "app/audio_worker.js", "app/audio.wasm", "app/AuditionEngineWeb.js", "app/AuditionPianoWeb.js",
        "documentation/projects/index.html", "examples/meridian/index.html",
    ]
    static let screenshot = "assets/meridian.webp"
    static let approved = File(size: 363_820, digest: "4ed27cd9677a0f467237b5248bfc3653e58c8a927e466391b9833e2d55ef333e")
    private static let pictures = [
        "assets/Shaker-1024.png": "5eba9bd4f92e60e8755c4f83ce4bc5adedb75684685e6f3bada76d157aaf61b8",
        "app/assets/Shaker-1024.png": "5eba9bd4f92e60e8755c4f83ce4bc5adedb75684685e6f3bada76d157aaf61b8",
        "assets/eclipse.webp": "ca19e2bb37b23bf25c35cb22e7fc5e29b294852cf6fdacde0d02109018560799",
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

    private func rows(_ entries: [String: File]) -> String {
        entries.map { "\($0.key)\t\($0.value.fields)\n" }.sorted().joined()
    }

    /// Check the reviewed delta as well as the current manifest. Updating the
    /// manifest must never silently replace a shared project's loader or runtime.
    func checkPlayer(since baseline: String) throws {
        try Self.checkPlayer(files.mapValues(\.digest), since: baseline)
    }

    static func checkPlayer(_ current: [String: String], since baseline: String) throws {
        func player(_ path: String) -> Bool { path.hasPrefix("play/") || path.hasPrefix("runtime/ftls/") }
        let old = try parse(baseline).filter { player($0.key) }
        let bytes = old.map { "\($0.key)\t\($0.value.fields)\n" }.sorted().joined()
        guard old.count == 16,
              try sha256(Data(bytes.utf8)) == "439bf68d521644a8ddf13be3413bff8da54a84614924e7c22d1121b04882f07b"
        else { throw ValidationError("Expected the reviewed v0.76.1 player and compiler inventory.") }
        let paths = Set(current.keys.filter(player))
        guard paths == Set(old.keys), paths.allSatisfy({ current[$0] == old[$0]?.digest }) else {
            throw ValidationError("Unexpected player changes since v0.76.1. Review the player and compiler files.")
        }
    }

    /// The full site TSV can serve unchanged as the next release's baseline.
    static func parse(_ baseline: String) throws -> [String: File] {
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
        return old
    }

    func changes(since baseline: String) throws -> (summary: String, table: String) {
        let old = try Self.parse(baseline)
        let oldBytes = old.values.reduce(0) { $0 + $1.size }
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
    static func check(archive: URL, manifest: String, examples: Data, retained: [String: File],
                      image: File = approved) throws -> Self {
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
        let expected = required.union(old.keys).union([screenshot]).union(retained.keys)
        var files = [String: File]()
        try read(archive, expected: expected) { path, data, file in
            if path == "app/assets/Examples.zip" {
                guard !examples.isEmpty, data == examples else { throw ValidationError("Unexpected Examples archive.") }
            }
            if let expected = retained[path] ?? (path == screenshot ? image : nil) {
                guard file == expected else { throw ValidationError("Changed release file \(path).") }
            } else if let expected = old[path] ?? pictures[path] {
                guard file.digest == expected else { throw ValidationError("Changed release file \(path).") }
            } else {
                try checkContent(data, path: path)
            }
            files[path] = file
        }
        return Self(files: files)
    }

    static func read(_ archive: URL, expected: Set<String>, selection: [String] = [],
                     member: (String, Data, File) throws -> Void) throws {
        let type = try FileManager.default.attributesOfItem(atPath: archive.path)[.type] as? FileAttributeType
        guard type == .typeRegular else { throw ValidationError("Expected a regular site archive.") }
        let members = try list(archive, expected: expected, selection: selection)
        // GNU tar -O concatenates regular members in archive order. Read
        // precisely the sizes listed above.
        try tar(archive, ["--extract", "--to-stdout"], selection: selection) { stream in
            for entry in members {
                var data = Data()
                while data.count < entry.size {
                    guard let part = try stream.read(upToCount: min(1 << 20, entry.size - data.count)),
                          !part.isEmpty else { throw ValidationError("Incomplete member \(entry.path).") }
                    data.append(part)
                }
                try member(entry.path, data, File(size: data.count, digest: sha256(data)))
            }
        }
    }

    // Both sides reach the job summary. Keep the same unambiguous ASCII
    // paths for the archived site and for files removed since publication.
    private static func validPath(_ path: String) -> Bool {
        !path.isEmpty && path.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".."
            }
    }

    private static func list(_ archive: URL, expected: Set<String>, selection: [String]) throws -> [Member] {
        let listing = try tar(archive, ["--list", "--verbose", "--numeric-owner", "--quoting-style=escape",
                                        "--quote-chars= ", "--absolute-names"],
                              selection: selection) { try $0.readToEnd() ?? Data() }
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
            let protected = ["play", "runtime/ftls", "orbit"].contains {
                key == $0 || key.hasPrefix($0 + "/")
            }
            if protected {
                guard directory ? expected.contains(where: { $0.hasPrefix(path + "/") }) : expected.contains(path)
                else { throw ValidationError("Unexpected site entry \(path).") }
            } else if !directory && path != screenshot && pictures[path] == nil {
                let suffix = (path as NSString).pathExtension
                let compressed = suffix == "gz" && path.hasPrefix("app/toolchain/")
                let excluded = ["screenshot", "movie", "replay", "flight", "recording", "gallery", "capture"]
                guard compressed || path == ".nojekyll" || path == "view/player.zip" || path == "app/assets/Examples.zip" ||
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
        // The analyzer loads on demand. Opening the site alone would
        // miss a broken audio worker or an HTML response for the module.
        if path == "app/audio.wasm" {
            guard data.count > 8, data.starts(with: [0, 97, 115, 109, 1, 0, 0, 0]) else {
                throw ValidationError("Expected an audio Wasm module at \(path).")
            }
        }
        if ["app/audio_worker.js", "app/AuditionEngineWeb.js", "app/AuditionPianoWeb.js"].contains(path),
           data.isEmpty {
            throw ValidationError("Empty audio script at \(path).")
        }
        // Also catch renamed captures, plain or packed replay JSON, and the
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

    private static func tar<T>(_ archive: URL, _ options: [String], selection: [String],
                               read: (FileHandle) throws -> T) throws -> T {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        task.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        task.arguments = options + ["--ignore-zeros", "--gzip", "--file", archive.path, "--"] + selection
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

    static func sha256(_ data: Data) throws -> String {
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
