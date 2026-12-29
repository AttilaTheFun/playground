import Foundation

/// Export only the selected text and a trusted, staged Shaker player. Never
/// walk the project or copy siblings, dotfiles or an existing Main.swift.
public enum GameSite {
    private struct Invalid: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    public static let assets = [
        "index.html", "player.css", "player.js", "runtime.js", "snapshot.js", "site.js",
        "LICENSE", "FTLS-LICENSE.txt", "Swift-LICENSE.txt", "WASI-LICENSES.txt", "ftls.json", "ftls.wasm",
    ]

    public static func export(source: Data, player: URL, name: String = "Shaker", to destination: URL) throws {
        guard source.count <= 65536, String(data: source, encoding: .utf8) != nil else {
            throw Invalid("Supply a UTF-8 Swift game up to 64 KiB.")
        }
        let files = FileManager.default
        guard player.isFileURL, destination.isFileURL, !files.fileExists(atPath: destination.path) else {
            throw Invalid("Choose a new output directory.")
        }
        let stage = destination.deletingLastPathComponent()
            .appendingPathComponent(".shaker-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        for name in assets {
            let url = player.appendingPathComponent(name)
            let attrs = try files.attributesOfItem(atPath: url.path)
            let limit = name == "ftls.wasm" ? 16 * 1024 * 1024 : 1024 * 1024
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let size = attrs[.size] as? NSNumber, (1...limit).contains(size.intValue)
            else { throw Invalid("Invalid player asset \(name).") }
            let data = try Data(contentsOf: url)
            if name == "index.html" {
                guard String(decoding: data, as: UTF8.self).contains(#"<html lang="en" data-runtime="local">"#)
                else { throw Invalid("Use a bundled Shaker game player.") }
            }
            try data.write(to: stage.appendingPathComponent(name), options: .withoutOverwriting)
        }
        let info = ["name": String(name.prefix(64)), "origin": "Local Swift"]
        let metadata = try JSONEncoder().encode(info)
        guard metadata.count <= 8192 else { throw Invalid("Project name is too long.") }
        try metadata.write(to: stage.appendingPathComponent("project.json"), options: .withoutOverwriting)
        try source.write(to: stage.appendingPathComponent("Main.swift"), options: .withoutOverwriting)
        try files.moveItem(at: stage, to: destination)
    }
}
