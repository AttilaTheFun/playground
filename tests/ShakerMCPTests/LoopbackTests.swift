#if os(Linux) || os(macOS)
  import Foundation
  import Testing
  #if os(Linux)
    import Glibc
  #else
    import Darwin
  #endif

  @Test func authenticatedHTTPAndImmediateRestart() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    try Data("func demo() {}".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let port = UInt16.random(in: 49152...65535)
    let host = "127.0.0.1:\(port)"
    let token = UUID().uuidString
    let auth = "Authorization: Bearer " + token
    let hello =
      #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#
    func request(
      _ status: Int, body: String = hello, authorization: String? = auth,
      authority: String = host, extra: String? = nil, length: Int? = nil
    ) throws -> String {
      #if os(Linux)
        let type = Int32(SOCK_STREAM.rawValue)
      #else
        let type = SOCK_STREAM
      #endif
      let fd = socket(AF_INET, type, 0)
      try #require(fd >= 0)
      defer { close(fd) }
      var address = sockaddr_in()
      #if os(macOS)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      #endif
      address.sin_family = sa_family_t(AF_INET)
      address.sin_port = port.bigEndian
      address.sin_addr.s_addr = inet_addr("127.0.0.1")
      let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      try #require(connected == 0)
      var timeout = timeval(tv_sec: 5, tv_usec: 0)
      try #require(
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
          == 0)
      let headers: [String?] = [
        "POST /mcp HTTP/1.1", "Host: " + authority, authorization, extra,
        "Content-Type: application/json", "Content-Length: \(length ?? body.utf8.count)",
      ]
      let payload = headers.compactMap { $0 }.joined(separator: "\r\n") + "\r\n\r\n" + body
      let client = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
      try client.write(contentsOf: Data(payload.utf8))
      let reply = String(decoding: try client.readToEnd() ?? Data(), as: UTF8.self)
      #expect(reply.hasPrefix("HTTP/1.1 \(status) "))
      return reply
    }

    for pass in 0...1 {
      let server = Process()
      server.executableURL = shakerBinary
      server.arguments = ["-d", "-p", String(port), file.path]
      server.environment = ["SHAKER_MCP_TOKEN": token]
      let log = Pipe()
      server.standardError = log
      try server.run()
      defer {
        if server.isRunning { server.terminate() }
        server.waitUntilExit()
      }
      let started = String(decoding: log.fileHandleForReading.availableData, as: UTF8.self)
      try #require(started.contains("Shaker MCP at http://" + host))
      if pass == 0 {
        _ = try request(401, authorization: nil)
        _ = try request(401, authorization: "Authorization: Bearer invalid")
        _ = try request(403, extra: "Origin: https://example.org")
        _ = try request(403, authority: "example.org")
        _ = try request(400, extra: "Transfer-Encoding: chunked")
        _ = try request(400, length: 1_048_577)
        _ = try request(400, extra: "MCP-Protocol-Version: 2025-03-26")
      }
      let before = try request(200, body: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
      #expect(before.contains("Call initialize first"))
      let initialized = try request(200)
      #expect(initialized.contains("2025-11-25"))
    }
  }
#endif
