#if os(macOS) || os(Linux)
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// One explicit desktop grant. The editor holds an exclusive lock on the
/// credentials until disconnect or exit. A stale file cannot start a session.
/// The helper never switches to a different grant while it is running.
public final class DesktopBridge {
    private struct Endpoint: Codable {
        let port: UInt16
        let token: String
    }

    private static let unavailable = ToolError(
        "Open Shaker and allow editing in Settings → MCP Setup. Then restart the Shaker connection.")
    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShakerAgent", isDirectory: true)
    }
    private static var location: String { folder.appendingPathComponent("session").path }
    private let owner: Int32
    private let clients: Int32

    private static func validateDirectory() throws {
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              info.st_mode & 0o077 == 0 else { throw unavailable }
    }

    private static func openPrivate(_ path: String, flags: Int32) throws -> Int32 {
        let fd = open(path, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        var info = stat()
        guard fd >= 0, fstat(fd, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_mode & 0o077 == 0, info.st_nlink == 1 else {
            if fd >= 0 { close(fd) }
            throw unavailable
        }
        return fd
    }

    public init(port: UInt16, token: String) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Self.validateDirectory()
        let fd = try Self.openPrivate(Self.location, flags: O_RDWR | O_CREAT)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Self.unavailable
        }
        do {
            // A new inode prevents disconnected clients from showing as live.
            let presence = Self.location + ".clients"
            _ = unlink(presence)
            let marker = try Self.openPrivate(presence, flags: O_RDWR | O_CREAT | O_EXCL)
            do {
                let bytes = try JSONEncoder().encode(Endpoint(port: port, token: token))
                guard ftruncate(fd, 0) == 0 else { throw Self.unavailable }
                try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: bytes)
                clients = marker
                owner = fd
            } catch {
                close(marker)
                throw error
            }
        } catch {
            _ = unlink(Self.location)
            close(fd)
            throw error
        }
    }

    public var hasClient: Bool {
        if flock(clients, LOCK_EX | LOCK_NB) != 0 { return errno == EWOULDBLOCK }
        flock(clients, LOCK_UN)
        return false
    }

    deinit {
        _ = unlink(Self.location + ".clients")
        _ = ftruncate(owner, 0)
        _ = unlink(Self.location)
        close(owner)
        close(clients)
    }

    private static func stillLive(_ fd: Int32) -> Bool {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_nlink == 1 else { return false }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    /// Invoked before SwiftUI starts. No paths, tokens or source in diagnostics.
    public static func serveStandardIO() {
        signal(SIGPIPE, SIG_IGN)
        do { try relay() } catch {
            try? FileHandle.standardError.write(contentsOf: Data((unavailable.description + "\n").utf8))
        }
    }

    private static func relay() throws {
        try validateDirectory()
        let fd = try openPrivate(location, flags: O_RDONLY)
        defer { close(fd) }
        guard stillLive(fd),
              let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 512)
        else { throw unavailable }
        let endpoint = try JSONDecoder().decode(Endpoint.self, from: data)
        guard endpoint.port != 0, (32...256).contains(endpoint.token.utf8.count),
              endpoint.token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw unavailable }
        let marker = try openPrivate(location + ".clients", flags: O_RDONLY)
        defer { close(marker) }
        guard flock(marker, LOCK_SH) == 0, stillLive(fd) else { throw unavailable }
        var line = Data()
        while true {
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty { return }
            for byte in chunk {
                if byte == 10 {
                    guard stillLive(fd) else { throw unavailable }
                    if let reply = try sendLine(line, to: endpoint) {
                        guard stillLive(fd) else { throw unavailable }
                        try FileHandle.standardOutput.write(contentsOf: reply + Data([10]))
                    }
                    line.removeAll(keepingCapacity: true)
                } else {
                    guard line.count < AgentSession.maxRequest else { throw unavailable }
                    line.append(byte)
                }
            }
        }
    }

    /// Talk directly to the fixed local peer. No proxies, redirects, retries,
    /// cookies, credential stores or environment-dependent networking.
    private static func sendLine(_ line: Data, to endpoint: Endpoint) throws -> Data? {
        #if os(Linux)
        let stream = Int32(SOCK_STREAM.rawValue)
        #else
        let stream = SOCK_STREAM
        #endif
        let fd = socket(AF_INET, stream, 0)
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        var address = sockaddr_in()
        #if os(macOS)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = endpoint.port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var timeout = timeval(tv_sec: 12, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 else { throw unavailable }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard status == 0 else { throw unavailable }
        let header = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(endpoint.port)\r\n"
            + "Authorization: Bearer \(endpoint.token)\r\nContent-Type: application/json\r\n"
            + "Connection: close\r\nContent-Length: \(line.count)\r\n\r\n"
        let socketFile = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try socketFile.write(contentsOf: Data(header.utf8) + line)
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count == 0 { break }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, response.count + count <= 8 * AgentSession.maxRequest else { throw unavailable }
            response.append(contentsOf: buffer.prefix(count))
        }
        if response.starts(with: "HTTP/1.1 202 ".utf8) { return nil }
        guard response.starts(with: "HTTP/1.1 200 ".utf8),
              let boundary = response.range(of: Data("\r\n\r\n".utf8)) else { throw unavailable }
        let body = Data(response[boundary.upperBound...])
        guard !body.contains(10), !body.isEmpty else { throw unavailable }
        return body
    }
}
#endif
