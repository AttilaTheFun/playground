// How the in-app web-run server (WebRunServer) decides which file a request
// maps to, kept apart from the sockets so it can be tested on its own. It
// serves only the bundled web-run page and the current build; each run is
// reached at its own address, and a request names a file inside the page's
// own folder or it is answered with nothing.

import Foundation

enum WebRunPath {
    /// What a request resolves to.
    enum Route: Equatable {
        case build          // the current build, /app.wasm
        case file(URL)      // a file in the site to send
        case notFound
    }

    /// The file `encodedRelative` (still percent-encoded, the run's prefix
    /// already removed) names inside `root`, or nil if it lies outside it.
    /// The name is decoded once and then refused if it still holds an encoded
    /// byte, a NUL or a backslash; the result is resolved — symbolic links and
    /// `.`/`..` included — and kept only when every component of `root` is a
    /// leading component of it, so a sibling whose name merely begins the same
    /// (`site` beside `site2`) is not treated as inside.
    static func within(_ root: URL, _ encodedRelative: String) -> URL? {
        guard let name = encodedRelative.removingPercentEncoding else { return nil }
        if name.contains("\u{0}") || name.contains("\\") { return nil }
        if name.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil { return nil }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let target = base.appendingPathComponent(name).resolvingSymlinksInPath().standardizedFileURL
        let baseParts = base.pathComponents
        let targetParts = target.pathComponents
        guard targetParts.count >= baseParts.count,
              Array(targetParts.prefix(baseParts.count)) == baseParts else { return nil }
        return target
    }

    /// The route for a request `target` (its path and any query). Every
    /// request carries the run's own `secret` as the first path component;
    /// without it the request is for no run of this page and gets nothing, so
    /// another program that reaches the loopback port is turned away. `site`
    /// is the bundled page.
    static func route(target: String, secret: String, site: URL?) -> Route {
        guard !secret.isEmpty else { return .notFound }
        var path = target == "/" ? "/index.html" : String(target.prefix { $0 != "?" })
        let lead = "/" + secret
        guard path == lead || path.hasPrefix(lead + "/") else { return .notFound }
        path = String(path.dropFirst(lead.count))
        if path.isEmpty || path == "/" { path = "/index.html" }
        if path == "/app.wasm" { return .build }
        guard let site, let file = within(site, String(path.dropFirst())) else { return .notFound }
        return .file(file)
    }
}
