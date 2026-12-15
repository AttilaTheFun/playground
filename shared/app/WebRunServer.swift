// "Run on the web": a tiny HTTP server on this device's loopback interface,
// the same on the iPhone, the Mac and Android. It serves the host's bundled
// web-run site (index.html, the DOM renderer, the generic iso_hot host,
// hot_host.js; `PlaygroundHostService.webRunSite`), the last build as
// /app.wasm and the run's sandbox read-only under /sandbox/. The shell shows
// the page in its web-run sheet (WebRunSheet, the Isomer module's WebView),
// whose engine instantiates the reactor with its own WebAssembly and mounts
// it as real DOM. The iPhone's and the Mac's web view engine (WebViewEngine)
// loads its native_head.html from it too.
//
// Plain BSD sockets: where a platform has none to listen on (the web page,
// and Windows' desktop host, which serve no web run), `publish` answers nil.

import Foundation

extension PlaygroundHostService {
    /// Serves the last build with this host's web-run site and answers the
    /// page's URL, for the web-run sheet.
    func publishWebRun() throws -> URL {
        let build = lastBuildPath()
        guard !build.isEmpty, let wasm = FileManager.default.contents(atPath: build) else {
            throw WebRunError("nothing built yet")
        }
        let site = webRunSite()
        guard !site.isEmpty else { throw WebRunError("this app carries no web-run page") }
        let sandbox = runSandboxPath()
        guard let page = WebRunServer.shared.publish(
            wasm: wasm, site: URL(fileURLWithPath: site),
            sandbox: sandbox.isEmpty ? nil : URL(fileURLWithPath: sandbox))
        else { throw WebRunError("the in-app web server did not start") }
        playgroundLog("[web-run] \(page.absoluteString)")
        return page
    }
}

struct WebRunError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

#if canImport(Darwin) || canImport(Glibc) || canImport(Android)

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#endif

final class WebRunServer: @unchecked Sendable {
    static let shared = WebRunServer()

    private let lock = NSLock()
    private var wasm = Data()
    private var site: URL?
    private var sandbox: URL?
    /// The listening socket's port, 0 while none listens.
    private var port: UInt16 = 0

    /// Serves `wasm` as /app.wasm beside `site`'s files (and `sandbox`'s under
    /// /sandbox/), listening first if no listener is up; answers the page's URL.
    func publish(wasm: Data, site: URL, sandbox: URL? = nil) -> URL? {
        let port = lock.withLock {
            self.wasm = wasm
            self.site = site
            self.sandbox = sandbox
            if self.port == 0 { self.port = Self.startListening(serving: self) }
            return self.port
        }
        guard port != 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/index.html")
    }

    /// The listener stopped (iOS reclaims a suspended app's sockets): the next
    /// publish listens again.
    fileprivate func listenerEnded() {
        lock.withLock { port = 0 }
    }

    // MARK: Answering

    fileprivate struct Response {
        var status = "200 OK"
        var type = "text/plain; charset=utf-8"
        var body = Data()

        static func notFound(_ why: String = "not found") -> Response {
            Response(status: "404 Not Found", body: Data(why.utf8))
        }
    }

    /// The answer to a request's target (its path, and any query).
    fileprivate func respond(to target: String) -> Response {
        let path = target == "/" ? "/index.html" : String(target.prefix { $0 != "?" })
        guard !path.contains("..") else { return Response(status: "400 Bad Request") }
        let (wasm, site, sandbox) = lock.withLock { (self.wasm, self.site, self.sandbox) }
        if path == "/app.wasm" {
            return wasm.isEmpty ? .notFound("no build") : Response(type: "application/wasm", body: wasm)
        }
        // The project sandbox (imported assets): /sandbox/<path>, and
        // /sandbox-list/<dir> as newline-separated names.
        for (prefix, listing) in [("/sandbox/", false), ("/sandbox-list/", true)] where path.hasPrefix(prefix) {
            guard let sandbox else { return .notFound("no sandbox") }
            let relative = String(path.dropFirst(prefix.count)).removingPercentEncoding ?? ""
            let file = sandbox.appendingPathComponent(relative)
            if listing {
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: file.path)) ?? []).sorted()
                return Response(body: Data(names.joined(separator: "\n").utf8))
            }
            return Self.file(file)
        }
        guard let site else { return .notFound() }
        return Self.file(site.appendingPathComponent(String(path.dropFirst())))
    }

    private static func file(_ url: URL) -> Response {
        guard let body = try? Data(contentsOf: url) else { return .notFound() }
        return Response(type: contentType(for: url.pathExtension), body: body)
    }

    private static func contentType(for pathExtension: String) -> String {
        switch pathExtension {
        case "html": "text/html; charset=utf-8"
        case "js": "text/javascript; charset=utf-8"
        case "wasm": "application/wasm"
        case "css": "text/css"
        case "json": "application/json"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "svg": "image/svg+xml"
        default: "application/octet-stream"
        }
    }
}

// MARK: - Sockets

extension WebRunServer {
    /// Listens on 127.0.0.1 (this device alone: the sheet's web view is the
    /// only client, and nobody else on a shared network may fetch the build,
    /// nor a Mac's firewall ask) at a port the system picks, and serves each
    /// connection off the accepting thread. Answers the port, 0 on failure.
    fileprivate static func startListening(serving server: WebRunServer) -> UInt16 {
        let listener = socket(AF_INET, streamType, 0)
        guard listener >= 0 else { return 0 }
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        guard inet_pton(AF_INET, "127.0.0.1", &address.sin_addr) == 1 else {
            close(listener)
            return 0
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard bound, listen(listener, 16) == 0 else {
            close(listener)
            return 0
        }
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                if client >= 0 {
                    DispatchQueue.global().async { Self.serve(client, for: server) }
                } else if errno != EINTR && errno != ECONNABORTED {
                    close(listener)
                    server.listenerEnded()
                    return
                }
            }
        }
        return UInt16(bigEndian: address.sin_port)
    }

    private static func serve(_ client: Int32, for server: WebRunServer) {
        defer { close(client) }
        #if canImport(Darwin)
        var on: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        // The request line and headers: up to their blank line (a GET has no body).
        var request = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while request.count < 65536, !request.ends(with: [13, 10, 13, 10]) {
            let count = buffer.withUnsafeMutableBytes { recv(client, $0.baseAddress, $0.count, 0) }
            guard count > 0 else { break }
            request += buffer[..<count]
        }
        let line = String(decoding: request.prefix { $0 != 13 && $0 != 10 }, as: UTF8.self)
        let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let response = server.respond(to: target)
        var bytes = Data("""
            HTTP/1.1 \(response.status)\r
            Content-Type: \(response.type)\r
            Content-Length: \(response.body.count)\r
            Cache-Control: no-store\r
            Connection: close\r
            \r

            """.utf8)
        bytes.append(response.body)
        bytes.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let count = send(client, raw.baseAddress! + sent, raw.count - sent, noSignal)
                guard count > 0 else { return }
                sent += count
            }
        }
    }

    // SOCK_STREAM is an enum on Glibc, an Int32 on Darwin and Android; a write
    // to a closed connection raises SIGPIPE unless the send says not to (or,
    // on Darwin, the socket: SO_NOSIGPIPE).
    #if canImport(Glibc)
    private static let streamType = Int32(SOCK_STREAM.rawValue)
    private static let noSignal = Int32(MSG_NOSIGNAL)
    #elseif canImport(Android)
    private static let streamType = Int32(SOCK_STREAM)
    private static let noSignal = Int32(MSG_NOSIGNAL)
    #else
    private static let streamType = SOCK_STREAM
    private static let noSignal: Int32 = 0
    #endif
}

private extension Array where Element == UInt8 {
    func ends(with suffix: [UInt8]) -> Bool {
        count >= suffix.count && Array(self[(count - suffix.count)...]) == suffix
    }
}

#else

final class WebRunServer: Sendable {
    static let shared = WebRunServer()

    func publish(wasm: Data, site: URL, sandbox: URL? = nil) -> URL? { nil }
}

#endif
