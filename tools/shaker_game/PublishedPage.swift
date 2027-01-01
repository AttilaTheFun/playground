import ArgumentParser
import Foundation

/// Keep the existing browser storage origin and page URL intact. Only the
/// published orbit/ subtree is retained, never the old home page or app.
enum PublishedPage {
    static let release = "https://github.com/AttilaTheFun/shaker/releases/download/v0.74.1/shaker-site.tar.gz"
    static let archive = ReleaseInventory.File(
        size: 195_314_040, digest: "e2dae851b29277cc580a49ba19918de0dded9c57d614ffe224c0c7503b3d5c9d"
    )

    static func pins(_ baseline: String) throws -> [String: ReleaseInventory.File] {
        let files = try ReleaseInventory.parse(baseline).filter { $0.key.hasPrefix("orbit/") }
        let rows = files.map { "\($0.key)\t\($0.value.fields)\n" }.sorted().joined()
        guard files.count == 42,
              try ReleaseInventory.sha256(Data(rows.utf8)) == "742860e67ea9a48f350f971cae9db9cccc965b7009bdf60aa9b90f3a92a11961"
        else { throw ValidationError("Expected the 42 reviewed orbit/ rows from the v0.74.1 site inventory.") }
        return files
    }

    static func stage(in site: URL, baseline: String, local: URL?) throws {
        let expected = try pins(baseline)
        let files = FileManager.default
        let work = site.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        let source = work.appendingPathComponent("shaker-site.tar.gz")
        if let local {
            try checkSize(local)
            // Read and unpack the same private copy, even if a shared cache changes.
            try files.copyItem(at: local, to: source)
        } else {
            let download = Process()
            download.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            download.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
            download.arguments = [
                "--disable", "--fail", "--silent", "--show-error", "--location", "--proto", "=https",
                "--proto-redir", "=https", "--retry", "3", "--max-filesize", String(archive.size),
                "--connect-timeout", "20", "--max-time", "300", "--output", source.path, release,
            ]
            try download.run()
            download.waitUntilExit()
            guard download.terminationStatus == 0 else {
                throw ValidationError("Could not download the v0.74.1 site. Supply SHAKER_SITE_0741_ARCHIVE for offline use.")
            }
        }
        try checkSize(source)
        let bytes = try Data(contentsOf: source, options: .alwaysMapped)
        guard try ReleaseInventory.sha256(bytes) == archive.digest else {
            throw ValidationError("The v0.74.1 site archive failed SHA-256 verification.")
        }
        try restore(source, into: site, work: work, expected: expected)
    }

    private static func checkSize(_ source: URL) throws {
        let info = try FileManager.default.attributesOfItem(atPath: source.path)
        guard (info[.type] as? FileAttributeType) == .typeRegular, (info[.size] as? Int) == archive.size else {
            throw ValidationError("Expected a regular v0.74.1 site archive of \(archive.size) bytes.")
        }
    }

    static func restore(_ source: URL, into site: URL, work: URL,
                        expected: [String: ReleaseInventory.File]) throws {
        let files = FileManager.default
        let entries = try files.contentsOfDirectory(atPath: site.path)
        guard !entries.contains(where: { $0.lowercased() == "orbit" }) else {
            throw ValidationError("Refusing to overwrite an existing orbit entry.")
        }
        // GNU tar streams the selected bytes to stdout. Only validated names
        // and content are written. An incomplete staging attempt stays private.
        try ReleaseInventory.read(source, expected: Set(expected.keys), selection: ["./orbit"]) { path, data, entry in
            guard expected[path] == entry else { throw ValidationError("Changed v0.74.1 file \(path).") }
            let target = work.appendingPathComponent(path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .withoutOverwriting)
        }
        try files.moveItem(at: work.appendingPathComponent("orbit"), to: site.appendingPathComponent("orbit"))
    }
}
