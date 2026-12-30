#if os(Linux) || os(macOS)
  import Foundation
  #if os(Linux)
    import Glibc
  #else
    import Darwin
  #endif

  /// Single-session, sequential Streamable HTTP. No browser access, SSE,
  /// URL credentials or secondary routes. Each response closes its connection.
  public struct LoopbackMCP: Sendable {
    let port: UInt16
    let session: AgentSession

    public init(port: UInt16, session: AgentSession) {
      self.port = port
      self.session = session
    }

    /// Pass zero to let the OS choose an available port. Report it only
    /// after the socket is listening. Cancellation retires the listener.
    public func serve(token: String, ready: @Sendable (UInt16) async -> Void) async throws {
      guard (32...256).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
      else { throw ToolError("Use a private MCP token of 32–256 printable ASCII characters.") }
      #if os(Linux)
        let type = Int32(SOCK_STREAM.rawValue)
      #else
        let type = SOCK_STREAM
      #endif
      let listener = socket(AF_INET, type, 0)
      guard listener >= 0 else { throw ToolError("Cannot open a TCP socket.") }
      defer { close(listener) }
      var reuse: Int32 = 1
      guard
        setsockopt(
          listener, SOL_SOCKET, SO_REUSEADDR, &reuse,
          socklen_t(MemoryLayout.size(ofValue: reuse))) == 0
      else { throw ToolError("Cannot configure the listener.") }
      var address = sockaddr_in()
      #if os(macOS)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      #endif
      address.sin_family = sa_family_t(AF_INET)
      address.sin_port = port.bigEndian
      address.sin_addr.s_addr = inet_addr("127.0.0.1")
      let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard bound == 0, listen(listener, 8) == 0 else {
        throw ToolError("Cannot listen on 127.0.0.1:\(port).")
      }
      var length = socklen_t(MemoryLayout<sockaddr_in>.size)
      let resolved = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          getsockname(listener, $0, &length)
        }
      }
      guard resolved == 0, fcntl(listener, F_SETFD, FD_CLOEXEC) == 0,
        fcntl(listener, F_SETFL, O_NONBLOCK) == 0 else {
        throw ToolError("Could not configure the MCP listener.")
      }
      let actual = UInt16(bigEndian: address.sin_port)
      await ready(actual)
      while !Task.isCancelled {
        // Do not occupy a Swift executor thread while waiting for a client.
        let pending = await withCheckedContinuation { continuation in
          DispatchQueue.global(qos: .utility).async {
            var fd = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            continuation.resume(returning: poll(&fd, 1, 500))
          }
        }
        if Task.isCancelled { return }
        if pending == 0 { continue }
        let client = accept(listener, nil, nil)
        if client < 0 {
          switch errno {
          case EINTR, ECONNABORTED, EAGAIN: continue
          case EMFILE, ENFILE:
            try await Task.sleep(for: .milliseconds(200))
            continue
          default: break
          }
          throw ToolError("Could not accept a connection.")
        }
        defer { close(client) }
        guard fcntl(client, F_SETFD, FD_CLOEXEC) == 0, fcntl(client, F_SETFL, 0) == 0 else { continue }
        #if os(macOS)
          var noSignal: Int32 = 1
          guard setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
                           socklen_t(MemoryLayout<Int32>.size)) == 0 else { continue }
        #endif
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
          setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0
        else { continue }
        do { try await handle(client, port: actual, token: token) } catch { reply(client, "400 Bad Request") }
      }
    }

    private func handle(_ client: Int32, port: UInt16, token: String) async throws {
      var data = Data()
      var buffer = [UInt8](repeating: 0, count: 8192)
      let deadline = ProcessInfo.processInfo.systemUptime + 8
      func more() throws {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          throw ToolError("Timeout")
        }
        let count = buffer.withUnsafeMutableBytes { recv(client, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { throw ToolError("Incomplete request") }
        data.append(contentsOf: buffer.prefix(count))
      }
      let boundary = Data("\r\n\r\n".utf8)
      while data.range(of: boundary) == nil {
        guard data.count < 16384 else {
          return reply(client, "431 Request Header Fields Too Large")
        }
        try more()
      }
      guard let split = data.range(of: boundary), split.lowerBound <= 16384,
        let header = String(data: data[..<split.lowerBound], encoding: .ascii)
      else {
        return reply(client, "400 Bad Request")
      }
      let lines = header.components(separatedBy: "\r\n")
      var fields: [String: String] = [:]
      for line in lines.dropFirst() {
        guard let colon = line.firstIndex(of: ":") else { return reply(client, "400 Bad Request") }
        let key = line[..<colon].lowercased()
        guard !key.isEmpty, !key.contains(where: { $0.isWhitespace }), fields[key] == nil else {
          return reply(client, "400 Bad Request")
        }
        fields[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
      }
      guard fields["host"] == "127.0.0.1:\(port)", fields["origin"] == nil else {
        return reply(client, "403 Forbidden")
      }
      guard fields["authorization"] == "Bearer " + token else {
        return reply(client, "401 Unauthorized")
      }
      guard lines.first == "POST /mcp HTTP/1.1" else {
        return reply(client, "405 Method Not Allowed")
      }
      guard fields["transfer-encoding"] == nil, let length = Int(fields["content-length"] ?? ""),
        (1...AgentSession.maxRequest).contains(length)
      else { return reply(client, "400 Bad Request") }
      guard fields["content-type"]?.lowercased().split(separator: ";").first == "application/json"
      else {
        return reply(client, "415 Unsupported Media Type")
      }
      if let version = fields["mcp-protocol-version"],
        !AgentSession.versions.contains(version)
      {
        return reply(client, "400 Bad Request")
      }
      let start = split.upperBound
      while data.count < start + length { try more() }
      guard data.count == start + length else { return reply(client, "400 Bad Request") }
      guard !Task.isCancelled else { return }
      if let result = try await session.receive(data.subdata(in: start..<data.count)) {
        if !Task.isCancelled { reply(client, "200 OK", result) }
      } else {
        reply(client, "202 Accepted")
      }
    }

    private func reply(_ client: Int32, _ status: String, _ body: Data = Data()) {
      let header =
        "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        + "Allow: POST\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n"
      #if os(Linux)
        let flags = Int32(MSG_NOSIGNAL)
      #else
        let flags: Int32 = 0
      #endif
      (Data(header.utf8) + body).withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count && !Task.isCancelled {
          let sent = send(client, base.advanced(by: offset), bytes.count - offset, flags)
          if sent < 0 && errno == EINTR { continue }
          guard sent > 0 else { return }
          offset += sent
        }
      }
    }
  }
#endif
