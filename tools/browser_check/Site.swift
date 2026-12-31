import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct Site {
    static let address = "https://orbit.test/game/"
    let root: URL

    struct Asset {
        let name: String
        let data: Data
        let type: String

        var headers: [[String: String]] {
            [["name": "Content-Type", "value": type],
             ["name": "Cross-Origin-Opener-Policy", "value": "same-origin"],
             ["name": "Cross-Origin-Embedder-Policy", "value": "require-corp"]]
        }
    }

    func asset(_ address: String) throws -> Asset {
        // No implicit network fallback, including root-relative links. A game
        // that only works at the domain root can't be shared in a subfolder.
        guard address.hasPrefix(Self.address), let url = URL(string: address),
              url.path.hasPrefix("/game/") || url.path == "/game" else { throw Failure("Request outside the site: \(address.prefix(120))") }
        // The combined site links its two sibling apps by directory.
        let resource = url.hasDirectoryPath ? url.appendingPathComponent("index.html") : url
        let name = String(resource.path.dropFirst(6))
        let base = root.resolvingSymlinksInPath()
        let file = base.appendingPathComponent(name).resolvingSymlinksInPath()
        guard file.path.hasPrefix(base.path + "/"), try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw Failure("Invalid site resource \(name)") }
        let types = ["html": "text/html; charset=utf-8", "js": "text/javascript", "mjs": "text/javascript",
                     "json": "application/json", "wasm": "application/wasm", "png": "image/png", "css": "text/css",
                     "ttf": "font/ttf", "otf": "font/otf", "woff": "font/woff", "woff2": "font/woff2"]
        return Asset(name: name, data: try Data(contentsOf: file, options: .mappedIfSafe),
                     type: types[file.pathExtension] ?? "application/octet-stream")
    }
}
