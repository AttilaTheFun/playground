import Foundation
import ShakerAutomation
import ShakerMCP
import Testing

private typealias Object = [String: Any]

private func request(_ session: AgentSession, _ method: String, _ params: Object = [:]) async throws
  -> Object
{
  let bytes = try JSONSerialization.data(withJSONObject: [
    "jsonrpc": "2.0", "id": 42, "method": method, "params": params,
  ])
  let reply = try await session.receive(bytes)
  let data = try #require(reply)
  let response = try #require(JSONSerialization.jsonObject(with: data) as? Object)
  #expect(response["id"] as? Int == 42)
  return response
}

private func tool(_ session: AgentSession, _ name: String, _ args: Object = [:]) async throws
  -> Object
{
  let response = try await request(session, "tools/call", ["name": name, "arguments": args])
  return try #require(response["result"] as? Object)
}

private func content(_ result: Object) throws -> Object {
  let items = try #require(result["content"] as? [Object])
  return try #require(items.first)
}

private func fields(_ result: Object) throws -> Object {
  let text = try #require(try content(result)["text"] as? String)
  return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
}

@Test func scopedSwiftChanges() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".swift")
  try Data("original".utf8).write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  let session = try AgentSession(url: url, executable: shakerBinary)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let inspected = try fields(await tool(session, "inspect"))
  let rev = try #require(inspected["revision"] as? String)
  let args = ["revision": rev, "source": "local"]
  let bad = try await request(
    session, "tools/call",
    [
      "name": "replace_source",
      "arguments": args.merging(["path": "../escape.swift"]) { $1 },
    ])
  #expect(bad["error"] != nil)
  _ = try fields(await tool(session, "replace_source", args))
  #expect(try Data(contentsOf: url) == Data("local".utf8))
  let old = try await tool(session, "replace_source", args)
  #expect(old["isError"] as? Bool == true)
  let current = try fields(await tool(session, "inspect"))
  try Data("remote".utf8).write(to: url, options: .atomic)
  let conflict = try await tool(
    session, "replace_source",
    [
      "revision": try #require(current["revision"] as? String), "source": "overwrite",
    ])
  #expect(conflict["isError"] as? Bool == true)
  #expect(try Data(contentsOf: url) == Data("remote".utf8))
}

@Test func scenePreviewAndModel() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".shaker")
  try Template.vase.document().encoded().write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  let session = try AgentSession(url: url, executable: shakerBinary)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let inspected = try fields(await tool(session, "inspect"))
  let rev = try #require(inspected["revision"] as? String)
  let original = try Data(contentsOf: url)
  for forbidden in [
    ["source": ["file": "../escape.swift", "swift": "oops"]],
    ["source": ["file": "Local.swift", "swift": "oops"]],
    ["environment": ["url": "https://example.org/map.hdr"]],
    ["import": ["path": "/outside.glb"]],
  ] {
    let result = try await tool(session, "edit", ["revision": rev, "edits": [forbidden]])
    #expect(result["isError"] as? Bool == true)
    #expect(try Data(contentsOf: url) == original)
  }
  let edit: Object = ["set": ["path": "vase", "field": "geometry.bulge", "value": 0.1] as Object]
  _ = try fields(await tool(session, "edit", ["revision": rev, "edits": [edit]]))
  let png = try content(await tool(session, "render"))
  let data = try #require(png["data"] as? String)
  #expect(Data(base64Encoded: data)?.starts(with: [137, 80, 78, 71]) == true)
  let model = try content(await tool(session, "export_glb"))
  let blob = try #require((model["resource"] as? Object)?["blob"] as? String)
  #expect(Data(base64Encoded: blob)?.starts(with: "glTF".utf8) == true)
}

var shakerBinary: URL {
  let env = ProcessInfo.processInfo.environment
  if let srcdir = env["TEST_SRCDIR"], let workspace = env["TEST_WORKSPACE"] {
    return URL(fileURLWithPath: srcdir).appendingPathComponent(workspace).appendingPathComponent(
      "shaker")
  }
  #if os(macOS)
    if let test = Bundle.allBundles.first(where: { $0.bundleURL.pathExtension == "xctest" }) {
      return test.bundleURL.deletingLastPathComponent().appendingPathComponent("shaker")
    }
  #endif
  return Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("shaker")
}

@Test func previewDeadlinesKeepSessionUsable() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".shaker")
  try Template.vase.document().encoded().write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  let session = try AgentSession(url: url, executable: shakerBinary, timeout: 0)
  let first = try await request(session, "tools/list")
  #expect((first["error"] as? Object)?["message"] as? String == "Call initialize first")
  let hello = try await request(session, "initialize", ["protocolVersion": "2025-03-26"])
  #expect((hello["result"] as? Object)?["protocolVersion"] as? String == "2025-11-25")
  for name in ["render", "export_glb"] {
    let failed = try await tool(session, name)
    #expect(failed["isError"] as? Bool == true)
    let message = try #require(try content(failed)["text"] as? String)
    #expect(message.contains("timed out"))
    _ = try fields(await tool(session, "inspect"))
  }
}
