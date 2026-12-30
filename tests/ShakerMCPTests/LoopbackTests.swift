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
      server.arguments = [
        "-d", "-p", String(port), file.path, "--player-url", "https://example.org/play/",
      ]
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
      #if !SWIFT_PACKAGE
        if pass == 0 {
          try counterAcrossTransports(file) { try request(200, body: $0) }
        }
      #endif
    }
  }

  #if !SWIFT_PACKAGE
    /// Two separate software clients edit one project. Each client must
    /// keep its own running state and refuse a stale revision on disk.
    private func counterAcrossTransports(_ file: URL, post: (String) throws -> String) throws {
      typealias Object = [String: Any]
      let swift = try String(contentsOfFile: "shared/sample_sources/Counter.swift", encoding: .utf8)
      try swift.write(to: file, atomically: true, encoding: .utf8)
      let process = Process()
      let stdin = Pipe()
      let stdout = Pipe()
      process.executableURL = shakerBinary
      process.arguments = ["mcp", file.path, "--player-url", "https://example.org/play/"]
      process.standardInput = stdin
      process.standardOutput = stdout
      process.standardError = FileHandle.nullDevice
      process.environment = [:]
      try process.run()
      let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
      DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: deadline)
      defer {
        try? stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        deadline.cancel()
        #expect(process.terminationStatus == 0)
      }

      var id = 0
      func rpc(_ http: Bool, _ method: String, _ params: Object) throws -> Object {
        id += 1
        let body = try JSONSerialization.data(withJSONObject: [
          "id": id, "jsonrpc": "2.0", "method": method, "params": params,
        ])
        let reply: Data
        if http {
          let raw = try post(String(decoding: body, as: UTF8.self))
          let split = try #require(raw.range(of: "\r\n\r\n"))
          reply = Data(raw[split.upperBound...].utf8)
        } else {
          try stdin.fileHandleForWriting.write(contentsOf: body + Data([10]))
          var bytes = Data()
          while bytes.last != 10 {
            let chunk = stdout.fileHandleForReading.availableData
            try #require(!chunk.isEmpty && bytes.count + chunk.count < 1_048_576)
            bytes.append(chunk)
          }
          reply = bytes
        }
        let result = try #require(JSONSerialization.jsonObject(with: reply) as? Object)
        #expect(result["id"] as? Int == id)
        return try #require(result["result"] as? Object)
      }
      func tool(_ http: Bool, _ name: String, _ args: Object = [:], error: Bool = false) throws
        -> Object
      {
        let response = try rpc(http, "tools/call", ["name": name, "arguments": args])
        try #require((response["isError"] as? Bool ?? false) == error)
        if error { return [:] }
        let items = try #require(response["content"] as? [Object])
        let text = try #require(items.first?["text"] as? String)
        return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
      }
      func preview(_ result: Object, _ count: Int) throws -> Object {
        let screen = try #require(result["screen"] as? Object)
        let buttons = try #require(screen["buttons"] as? [Object])
        #expect(screen["labels"] as? [String] == ["Hello from Isomer!", "Tapped \(count) times"])
        return [
          "preview": try #require(result["preview"] as? String),
          "id": try #require(buttons.first?["id"] as? String),
        ]
      }

      _ = try rpc(false, "initialize", ["protocolVersion": "2025-11-25"])
      let local = try #require(try tool(false, "inspect")["revision"] as? String)
      let remote = try #require(try tool(true, "inspect")["revision"] as? String)
      _ = try tool(true, "source_link", ["revision": remote], error: true)
      let a = try preview(tool(false, "run", ["revision": local]), 0)
      let b = try preview(tool(true, "run", ["revision": remote]), 0)
      let draft = try tool(false, "source_link", ["revision": local])
      let url = try #require(draft["url"] as? String)
      #expect(url.hasPrefix("https://example.org/play/#swift="))
      #expect(draft["sourceBytes"] as? Int == swift.utf8.count)
      #expect(draft["assets"] as? [String] == [])
      #expect(try tool(true, "source_link", ["revision": remote])["url"] as? String == url)
      _ = try preview(tool(false, "tap", a), 1)
      _ = try tool(true, "tap", a, error: true)
      _ = try preview(tool(true, "tap", b), 1)

      let change = swift.replacingOccurrences(of: "+= 1", with: "+= 3")
      let saved = try tool(true, "replace_source", ["revision": remote, "source": change])
      _ = try tool(false, "source_link", ["revision": local], error: true)
      _ = try tool(false, "replace_source", ["revision": local, "source": swift], error: true)
      #expect(try String(contentsOf: file, encoding: .utf8) == change)
      let refreshed = try tool(false, "inspect")
      #expect(refreshed["source"] as? String == change)
      let c = try preview(
        tool(false, "run", ["revision": try #require(refreshed["revision"] as? String)]), 1)
      let d = try preview(
        tool(true, "run", ["revision": try #require(saved["revision"] as? String)]), 1)
      let localLast = try preview(tool(false, "tap", c), 4)
      let last = try preview(tool(true, "tap", d), 4)
      let bad = try tool(
        true, "replace_source",
        [
          "revision": try #require(saved["revision"] as? String),
          "source": "import SwiftUI\nfunc broken(",
        ])
      _ = try tool(true, "run", ["revision": try #require(bad["revision"] as? String)], error: true)
      _ = try tool(
        true, "source_link", ["revision": try #require(bad["revision"] as? String)], error: true)
      let invalid = try tool(false, "inspect")
      _ = try tool(
        false, "run", ["revision": try #require(invalid["revision"] as? String)], error: true)
      _ = try preview(tool(false, "tap", localLast), 7)
      _ = try preview(tool(true, "tap", last), 7)
    }
  #endif
#endif
