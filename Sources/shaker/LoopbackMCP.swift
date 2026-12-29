#if os(Linux) || os(macOS)
  import ArgumentParser
  import Foundation
  import ShakerMCP
  #if os(Linux)
    import Glibc
  #else
    import Darwin
  #endif

  /// Single-project, sequential Streamable HTTP. No browser access, SSE,
  /// URL credentials or secondary routes. Each response closes its connection.
  struct LoopbackMCP {
    let port: UInt16
    let session: AgentSession

    func serve() async throws {
      guard let token = ProcessInfo.processInfo.environment["SHAKER_MCP_TOKEN"],
        (32...256).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) })
      else {
        throw ValidationError(
          "Set SHAKER_MCP_TOKEN to a random private value of 32–256 printable ASCII characters.")
      }
      guard port != 0 else { throw ValidationError("Specify a nonzero port.") }
      #if os(Linux)
        let type = Int32(SOCK_STREAM.rawValue)
      #else
        let type = SOCK_STREAM
      #endif
      let listener = socket(AF_INET, type, 0)
      guard listener >= 0 else { throw ValidationError("Cannot open a TCP socket.") }
      defer { close(listener) }
      var reuse: Int32 = 1
      guard
        setsockopt(
          listener, SOL_SOCKET, SO_REUSEADDR, &reuse,
          socklen_t(MemoryLayout.size(ofValue: reuse))) == 0
      else { throw ValidationError("Cannot configure the listener.") }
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
        throw ValidationError("Cannot listen on 127.0.0.1:\(port).")
      }
      try FileHandle.standardError.write(
        contentsOf: Data("Shaker MCP at http://127.0.0.1:\(port)/mcp\n".utf8))
      while true {
        let client = accept(listener, nil, nil)
        if client < 0 {
          switch errno {
          case EINTR, ECONNABORTED: continue
          case EMFILE, ENFILE:
            try await Task.sleep(for: .milliseconds(200))
            continue
          default: break
          }
          throw ValidationError("Could not accept a connection.")
        }
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
          setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0
        else { continue }
        do { try await handle(client, token: token) } catch { reply(client, "400 Bad Request") }
      }
    }

    private func handle(_ client: Int32, token: String) async throws {
      var data = Data()
      var buffer = [UInt8](repeating: 0, count: 8192)
      let deadline = ProcessInfo.processInfo.systemUptime + 8
      func more() throws {
        guard ProcessInfo.processInfo.systemUptime < deadline else {
          throw ValidationError("Timeout")
        }
        let count = buffer.withUnsafeMutableBytes { recv(client, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { throw ValidationError("Incomplete request") }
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
      if let result = try await session.receive(data.subdata(in: start..<data.count)) {
        reply(client, "200 OK", result)
      } else {
        reply(client, "202 Accepted")
      }
    }

    private func reply(_ client: Int32, _ status: String, _ body: Data = Data()) {
      let header =
        "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        + "Allow: POST\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n"
      let file = FileHandle(fileDescriptor: client, closeOnDealloc: false)
      try? file.write(contentsOf: Data(header.utf8) + body)
    }
  }
#endif
