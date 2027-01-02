import Foundation
import ShakerAutomation
import ShakerMCP
import ShakerMedia
import ShakerWorkspace
import Testing
#if os(Linux)
  import Glibc
#elseif os(macOS)
  import Darwin
#endif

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

@Test(arguments: ["Package.swift", "Package@swift-6.0.swift"])
func manifestRequiresExplicitSelectionAndHasNoPlayerTools(_ name: String) async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let manifest = folder.appendingPathComponent(name)
  try Data("// manifest".utf8).write(to: manifest)
  #expect(throws: (any Error).self) {
    try AgentSession(url: folder, executable: shakerBinary, games: true)
  }
  let player = try LinkPlayer("https://example.org/play/")
  let editor = try AgentSession(url: manifest, executable: shakerBinary, games: true, linkPlayer: player)
  _ = try await request(editor, "initialize", ["protocolVersion": "2025-11-25"])
  let list = try await request(editor, "tools/list")
  let tools = try #require((list["result"] as? Object)?["tools"] as? [Object])
  #expect(tools.compactMap { $0["name"] as? String } == ["inspect", "replace_source"])
  let inspected = try fields(await tool(editor, "inspect"))
  #expect(inspected["source"] as? String == "// manifest")
  try Data("// game".utf8).write(to: folder.appendingPathComponent("Main.swift"))
  let game = try AgentSession(url: folder, executable: shakerBinary, games: true, linkPlayer: player)
  _ = try await request(game, "initialize", ["protocolVersion": "2025-11-25"])
  let selected = try fields(await tool(game, "inspect"))
  #expect(selected["file"] as? String == "Main.swift")
  #expect(try Data(contentsOf: manifest) == Data("// manifest".utf8))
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

@Test(arguments: [0.0, 0.000_000_001])
func previewDeadlinesKeepSessionUsable(timeout: TimeInterval) async throws {
  #if os(Linux) || os(macOS)
    // Like the CLI, let writes fail when a deadline closes the worker's
    // pipe. The one-nanosecond case can expire before the first write.
    signal(SIGPIPE, SIG_IGN)
  #endif
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".shaker")
  try Template.vase.document().encoded().write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  // A caller with no time left must fail before process launch. Using a
  // missing executable distinguishes the deadline from a launch failure.
  let missing = url.appendingPathExtension("missing")
  // Also exercise the running worker with a positive one-nanosecond budget.
  let session = try AgentSession(
    url: url, executable: timeout == 0 ? missing : shakerBinary, timeout: timeout)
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

#if !SWIFT_PACKAGE
  @Test func warmSwiftGameKeepsTheLastGoodRevision() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    let swift = """
      struct State {
        var phase: Float
        var score: Float
        var x: Float
        var a: Float
        var b: Float
        var c: Float
        var d: Float
        var e: Float
      }
      func shakerV1() -> Float { 1 }
      func points() -> Float { return 2 }
      func step(_ s: State, _ dt: Float, _ x: Float, _ down: Float) -> State {
        var next: State = s
        if down == 2 { next.phase = 1 }
        if down == 1 { next.x = x }
        if dt > 0 { next.score += points() }
        return next
      }
      func draw(_ s: State, _ i: Float) -> State {
        var mark: State = s
        mark.phase = 0
        if i == 0 { mark.phase = 1 }
        return mark
      }
      """
    try Data(swift.utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let session = try AgentSession(
      url: url, executable: shakerBinary, games: true,
      linkPlayer: LinkPlayer("https://example.org/play/"))
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    let initial = try fields(await tool(session, "inspect"))
    let id = try #require(initial["revision"] as? String)
    let premature = try await tool(session, "source_link", ["revision": id])
    #expect(premature["isError"] as? Bool == true)
    let first = try fields(await tool(session, "run", ["revision": id]))
    let draft = try fields(await tool(session, "source_link", ["revision": id]))
    #expect((draft["url"] as? String)?.hasPrefix("https://example.org/play/#swift=") == true)
    #expect(draft["sourceBytes"] as? Int == swift.utf8.count)
    #expect(draft["assets"] as? [String] == [])
    #expect(first["marks"] as? Int == 1)
    let play = try fields(await tool(session, "step", ["frames": 3, "start": true, "x": 50]))
    #expect(play["state"] as? [Int] == [1, 6, 50, 0, 0, 0, 0, 0])
    let invalid = try await tool(session, "step", ["frames": 121])
    #expect(invalid["isError"] as? Bool == true)

    let edit = swift.replacingOccurrences(of: "return 2", with: "return 3")
    let saved = try fields(await tool(session, "replace_source", ["revision": id, "source": edit]))
    let rev = try #require(saved["revision"] as? String)
    let stale = try await tool(session, "run", ["revision": id])
    #expect(stale["isError"] as? Bool == true)
    let oldLink = try await tool(session, "source_link", ["revision": id])
    #expect(oldLink["isError"] as? Bool == true)
    let warm = try fields(await tool(session, "run", ["revision": rev]))
    #expect((warm["reusedFunctions"] as? Int ?? 0) > 0)
    #expect(warm["state"] as? [Int] == play["state"] as? [Int])
    var score = 6
    for bad in [
      "func incomplete(",
      edit.replacingOccurrences(of: "mark.phase = 1", with: "mark.phase = 4"),
      edit.replacingOccurrences(of: "return next", with: "while true {}\nreturn next"),
      edit.replacingOccurrences(of: "return next", with: "next.x = 0 / 0\nreturn next"),
      edit.replacingOccurrences(of: "_ down: Float", with: "_ down: Double"),
    ] {
      try Data(bad.utf8).write(to: url, options: .atomic)
      let check = try fields(await tool(session, "inspect"))
      let failed = try await tool(
        session, "run", ["revision": try #require(check["revision"] as? String)])
      #expect(failed["isError"] as? Bool == true)
      let resumed = try fields(await tool(session, "step"))
      score += 3
      #expect(resumed["revision"] as? String == rev)
      #expect(resumed["state"] as? [Int] == [1, score, 50, 0, 0, 0, 0, 0])
    }
    // An edit may be playable only with the state from an earlier run.
    // Sharing should refuse a game that a new recipient cannot launch.
    let coldTrap = edit.replacingOccurrences(
      of: "mark.phase = 1", with: "mark.phase = 1; if s.phase == 0 { mark.phase = 4 }")
    try Data(coldTrap.utf8).write(to: url, options: .atomic)
    let current = try fields(await tool(session, "inspect"))
    let args = ["revision": try #require(current["revision"] as? String)]
    let continued = try fields(await tool(session, "run", args))
    #expect(continued["state"] as? [Int] == [1, score, 50, 0, 0, 0, 0, 0])
    let refused = try await tool(session, "source_link", args)
    #expect(refused["isError"] as? Bool == true)
    let after = try fields(await tool(session, "step"))
    #expect(after["state"] as? [Int] == [1, score + 3, 50, 0, 0, 0, 0, 0])
    let image = try content(await tool(session, "render"))
    let data = try #require(image["data"] as? String)
    #expect(Data(base64Encoded: data)?.starts(with: [137, 80, 78, 71]) == true)
  }
#endif

@Test func sharedWebRefusals() throws {
  struct Cases: Decodable {
    let sections: [[UInt8]]
    let marks: [[Float?]]
    let states: [[Float?]]
    let markCount: Int
  }
  let url: URL
  if ProcessInfo.processInfo.environment["TEST_SRCDIR"] != nil {
    url = shakerBinary.deletingLastPathComponent().appendingPathComponent(
      "tests/remix/Refusals.json")
  } else {
    url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("remix/Refusals.json")
  }
  let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
  for suffix in cases.sections {
    #expect(throws: (any Error).self) {
      try GameFrame.checkModule([0, 97, 115, 109, 1, 0, 0, 0] + suffix)
    }
  }
  let zero = [Float](repeating: 0, count: 8)
  func frame(_ state: [Float], _ marks: [[Float]]) throws -> GameFrame {
    try GameFrame(state: state, marks: marks, compileMS: 0, reusedFunctions: 0, wasmBytes: 0)
  }
  for mark in cases.marks {
    #expect(throws: (any Error).self) { try frame(zero, [mark.map { $0 ?? .nan }]) }
  }
  for state in cases.states {
    #expect(throws: (any Error).self) { try frame(state.map { $0 ?? .nan }, []) }
  }
  let mark: [Float] = [1, 0, 0, 0, 1, 1, 0, 0]
  #expect(throws: (any Error).self) {
    try frame(zero, Array(repeating: mark, count: cases.markCount))
  }
  _ = try frame(zero, Array(repeating: mark, count: 512))
}

#if os(Linux) || os(macOS)
  // Only the test worker signals itself. It records its PID so the parent
  // can check that the timeout has already reaped it before returning.
  @Test(arguments: ["stop", "ignore"])
  func unresponsivePreview(_ fault: String) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let worker = folder.appendingPathComponent(fault)
    let frame = try GameFrame(
      state: [1, 3, 180, 0, 0, 0, 0, 0], marks: [], compileMS: 0, reusedFunctions: 0, wasmBytes: 1)
    let reply = String(decoding: try JSONEncoder().encode(GameReply.frame(frame)), as: UTF8.self)
    // Executing a freshly written script races other tests spawning
    // processes on Linux (ETXTBSY). Only the input changes per case.
    let fixture = URL(fileURLWithPath: "tests/fixtures/unresponsive-worker.sh")
    try FileManager.default.createSymbolicLink(at: worker, withDestinationURL: fixture)
    try Data((reply + "\n").utf8).write(to: worker.appendingPathExtension("reply"))
    func checkReaped() throws {
      let text = try String(contentsOf: worker.appendingPathExtension("pid"), encoding: .utf8)
      let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
      try #require(pid > 0)
      var status: Int32 = 0
      let result = waitpid(pid, &status, WNOHANG)
      let code = errno
      #expect(result == -1 && code == ECHILD)
    }

    let game = GamePlayer(executable: worker)
    _ = try game.run(source: Data("swift".utf8))
    let start = ContinuousClock.now
    #expect(throws: (any Error).self) { try game.run(frames: 1) }
    let elapsed = start.duration(to: .now)
    #expect(elapsed >= .seconds(5) && elapsed < .seconds(7))
    try checkReaped()
    _ = try game.run(frames: 1)
    let restored = try Data(contentsOf: worker.appendingPathExtension("restored"))
    let resumed = try JSONDecoder().decode(GameRequest.self, from: restored)
    #expect(resumed.state == frame.state)
    #expect(resumed.source == "swift")

    try FileManager.default.removeItem(at: worker.appendingPathExtension("pid"))
    let file = folder.appendingPathComponent("scene.shaker")
    try Template.vase.document().encoded().write(to: file)
    let session = try AgentSession(url: file, executable: worker, timeout: 0.25)
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    let before = ContinuousClock.now
    let failed = try await tool(session, "render")
    #expect(failed["isError"] as? Bool == true)
    let message = try #require(try content(failed)["text"] as? String)
    #expect(message.contains("timed out"))
    #expect(before.duration(to: .now) < .seconds(2))
    try checkReaped()
    _ = try fields(await tool(session, "inspect"))
  }
#endif

@Test func trustedSourceLinkBase() throws {
  for base in [
    "https://example.org/shaker/play/", "http://127.0.0.1:8080/", "http://localhost:8421/site/",
  ] {
    _ = try LinkPlayer(base)
  }
  for invalid in [
    "https://example.org/play/#secret", "https://example.org/?key=123",
    "https://id:password@example.org/play/", "http://example.org/play/",
    "https://example.org/../other/", "file:///tmp/play", "javascript:alert(1)",
    "http://localhost.example.org/", "http://localhost:65536/", "https://example.org/\n",
  ] {
    #expect(throws: (any Error).self) { try LinkPlayer(invalid) }
  }
}

@Test func sourceLinksRequireHostOptIn() async throws {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
  try Data("import SwiftUI\n".utf8).write(to: file)
  defer { try? FileManager.default.removeItem(at: file) }
  for enabled in [false, true] {
    let session = try AgentSession(
      url: file, executable: shakerBinary, games: true,
      linkPlayer: enabled ? try LinkPlayer("https://example.org/play/") : nil)
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    let list = try await request(session, "tools/list")
    let tools = try #require((list["result"] as? Object)?["tools"] as? [Object])
    #expect(tools.contains { $0["name"] as? String == "source_link" } == enabled)
    let inspected = try fields(await tool(session, "inspect"))
    let revision = try #require(inspected["revision"] as? String)
    let override = try await request(session, "tools/call", [
      "name": "source_link", "arguments": ["revision": revision, "url": "https://other.invalid/"],
    ])
    #expect(override["error"] != nil)
    let response = try await request(session, "tools/call", [
      "name": "source_link", "arguments": ["revision": revision],
    ])
    if enabled {
      let result = try #require(response["result"] as? Object)
      #expect(result["isError"] as? Bool == true)
      let message = try #require(try content(result)["text"] as? String)
      #expect(message.contains("Inspect and run the current source"))
    } else {
      #expect(response["error"] != nil)
    }
  }
}

#if !SWIFT_PACKAGE
  private func counterRevision(_ session: AgentSession) async throws -> String {
    let info = try fields(await tool(session, "inspect"))
    return try #require(info["revision"] as? String)
  }
  func verifyCounter(_ response: [String: Any], _ count: Int) throws -> [String: Any] {
    let frame = try #require(response["screen"] as? Object)
    let state = try #require(frame["state"] as? Object)
    #expect(state["count"] as? Int == count)
    #expect(frame["title"] as? String == "Test taps")
    #expect(frame["labels"] as? [String] == ["Hello from Isomer!", "Tapped \(count) times"])
    let buttons = try #require(frame["buttons"] as? [Object])
    #expect(buttons.count == 1)
    #expect(buttons.first?["label"] as? String == "Tap me")
    return [
      "preview": try #require(response["preview"] as? String),
      "id": try #require(buttons.first?["id"] as? String),
    ]
  }

  @Test func counterScreenRunsTapsAndPreservesTheLastGoodRevision() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    let source = try String(contentsOfFile: "tests/fixtures/swiftui/TapState.swift", encoding: .utf8)
    try source.write(to: url, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: url) }
    let session = try AgentSession(url: url, executable: shakerBinary, games: true)
    _ = try await request(session, "initialize", ["protocolVersion": "2025-06-18"])
    let first = try await counterRevision(session)
    let zero = try fields(await tool(session, "run", ["revision": first]))
    let tap = try verifyCounter(zero, 0)
    let one = try fields(await tool(session, "tap", tap))
    _ = try verifyCounter(one, 1)
    let stale = try await tool(session, "tap", tap)
    #expect(stale["isError"] as? Bool == true)
    let changed = source.replacingOccurrences(of: "count = 0", with: "count = 28")
      .replacingOccurrences(of: "+= 1", with: "+= 3")
    _ = try fields(await tool(session, "replace_source", ["revision": first, "source": changed]))
    let second = try await counterRevision(session)
    let kept = try fields(await tool(session, "run", ["revision": second]))
    let again = try verifyCounter(kept, 1)
    let four = try fields(await tool(session, "tap", again))
    let after = try verifyCounter(four, 4)
    try "import SwiftUI\nfunc broken(".write(to: url, atomically: true, encoding: .utf8)
    let broken = try await counterRevision(session)
    let failure = try await tool(session, "run", ["revision": broken])
    #expect(failure["isError"] as? Bool == true)
    let seven = try fields(await tool(session, "tap", after))
    _ = try verifyCounter(seven, 7)
    #expect(seven["revision"] as? String == second)
    try changed.write(to: url, atomically: true, encoding: .utf8)
    let fixed = try await counterRevision(session)
    let invalid = try await tool(session, "run", ["revision": fixed, "reset": 1])
    #expect(invalid["isError"] as? Bool == true)
    let fresh = try fields(await tool(session, "run", ["revision": fixed, "reset": true]))
    _ = try verifyCounter(fresh, 28)
  }
#endif

#if !SWIFT_PACKAGE
  @Test func screenEditsAreAtomicAcrossTrapsAndSlotReordering() throws {
    let player = GamePlayer(executable: shakerBinary)
    let source = #"""
      import SwiftUI
      struct Meter: View {
          @State private var count = 2147483647
          @State private var ready = false
          var body: some View {
              VStack {
                  Text("Value \(count)")
                  if ready { Text("Done") } else { Text("Wait") }
                  Button("Next") { ready = !ready; count += 1 }
              }
          }
      }
      """#
    let initial = try player.runScreen(source: Data(source.utf8))
    #expect(initial.labels == ["Value 2147483647", "Wait"])
    let id = try #require(initial.buttons.first?.id)
    #expect(throws: (any Error).self) { try player.runScreen(tap: id) }
    #expect(player.screen?.state["ready"] == .boolean(false))
    #expect(player.screen?.state["count"] == .integer(Int32.max))
    let fixed = source.replacingOccurrences(of: "+= 1", with: "-= 1")
    _ = try player.runScreen(source: Data(fixed.utf8))
    let updated = try player.runScreen(tap: id)
    #expect(updated.labels == ["Value 2147483646", "Done"])
    let reordered = fixed.replacingOccurrences(
      of: "@State private var count = 2147483647\n    @State private var ready = false",
      with: "@State private var ready = false\n    @State private var count = 0")
    #expect(reordered != fixed)
    let kept = try player.runScreen(source: Data(reordered.utf8))
    #expect(kept.state == updated.state)
    let changed = reordered.replacingOccurrences(of: "count", with: "other")
      .replacingOccurrences(of: "ready", with: "count")
    #expect(throws: (any Error).self) { try player.runScreen(source: Data(changed.utf8)) }
    let next = try player.runScreen(tap: id)
    #expect(next.labels == ["Value 2147483645", "Wait"])
    let reset = try player.runScreen(source: Data(changed.utf8), reset: true)
    #expect(reset.state["count"] == .boolean(false))
    #expect(reset.state["other"] == .integer(0))
  }
#endif

@MainActor private final class DraftHost {
  var draft = SourceDraft("saved")
  var writes = 0
  func use(_ value: SourceDraft) { draft = value }
  func connect(_ url: URL) -> EditorConnection {
    EditorConnection(file: url, read: { self.draft }, write: { self.writes += 1; self.draft = $0 })
  }
  func type(_ value: String) { draft.type(value) }
  func undo() { draft.undo() }
  func redo() { draft.redo() }
}

@Test(arguments: [false, true])
func desktopEndpointFollowsOnlyTheAttachedEditor(preview: Bool) async throws {
  let endpoint = await DesktopEditorEndpoint(preview: preview)
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  func names() async throws -> [String] {
    let list = try await request(session, "tools/list")
    let tools = try #require((list["result"] as? Object)?["tools"] as? [Object])
    return tools.compactMap { $0["name"] as? String }
  }
  let tools = ["inspect", "replace_source"] + (preview ? ["run", "tap"] : [])
  #expect(try await names() == tools)
  func denied(_ name: String, _ input: Object = [:]) async throws -> String {
    let response = try await tool(session, name, input)
    #expect(response["isError"] as? Bool == true)
    return try #require(try content(response)["text"] as? String)
  }
  let idle = "No active document. Open a Swift file in Shaker."
  #expect(try await denied("inspect") == idle)
  #expect(try await denied("replace_source", ["revision": "", "source": "lost"]) == idle)
  if preview {
    #expect(try await denied("run", ["revision": ""]) == idle)
    #expect(try await denied("tap", ["preview": "", "id": ""]) == idle)
  }
  // Duplicate names, identical bytes, even the same draft revision. The
  // attachment must distinguish these without disclosing either directory.
  let a = DraftHost(), b = DraftHost()
  let draft = SourceDraft(String(repeating: "x", count: 8192) + "unique text")
  await a.use(draft)
  await b.use(draft)
  let first = await a.connect(URL(fileURLWithPath: "/private/a/App.swift"))
  let second = await b.connect(URL(fileURLWithPath: "/private/b/App.swift"))
  let report: DesktopEditorEndpoint.LiveReader = { revision in
    .init(name: "jumpV1", installed: revision, samples: [0, 4], diagnostic: nil, calls: 2, lastValue: 3)
  }
  let one = try #require(await endpoint.attach(first, live: report))
  let source = try fields(await tool(session, "inspect"))
  #expect(source["file"] as? String == "App.swift")
  let revision = try #require(source["revision"] as? String)
  if preview {
    let status = try #require(source["liveFunction"] as? Object)
    #expect(status["installedRevision"] as? String == revision)
    #expect(status["samples"] as? [Float] == [0, 4])
    #expect(status["calls"] as? Int == 2)
    #expect(status["lastValue"] as? Float == 3)
  } else {
    #expect(source["liveFunction"] == nil)
  }
  let cursor = try #require(source["nextCursor"] as? String)
  let tail = try fields(await tool(session, "inspect", ["cursor": cursor]))
  #expect(tail["source"] as? String == "unique text")
  #expect(tail["revision"] as? String == revision)
  #expect(tail["liveFunction"] == nil)
  let two = try #require(await endpoint.attach(second))
  #expect(one != two)
  await endpoint.detach(one)
  await #expect(throws: EditorConnection.Failure.disconnected) { try await first.inspect() }
  #expect(try await names() == tools)
  _ = try await denied("inspect", ["cursor": cursor])
  _ = try await denied("replace_source", ["revision": revision, "match": "unique", "source": "lost"])
  let current = try fields(await tool(session, "inspect"))
  #expect(current["liveFunction"] == nil)
  let active = try #require(current["revision"] as? String)
  #expect(active != revision)
  if preview {
    #expect(try await denied("run", ["revision": active]) == "Preview is unavailable for the active document.")
  }
  let revised = try fields(await tool(session, "replace_source", [
    "revision": active, "match": "unique text", "source": "agent",
  ]))
  let next = try fields(await tool(session, "inspect"))
  #expect(revised["revision"] as? String == next["revision"] as? String)
  #expect(await a.draft.text == draft.text)
  #expect(await b.draft.text.hasSuffix("agent"))
  await b.undo()
  #expect(await b.draft.text == draft.text)
  await endpoint.detach(two)
  #expect(try await denied("inspect") == idle)
  #expect(try await names() == tools)
  let again = await a.connect(URL(fileURLWithPath: "/private/a/App.swift"))
  _ = try #require(await endpoint.attach(again))
  _ = try await denied("replace_source", ["revision": revision, "match": "unique", "source": "lost"])
  await endpoint.disconnect()
  await #expect(throws: EditorConnection.Failure.disconnected) { try await again.inspect() }
  #expect(try await denied("inspect") == EditorConnection.Failure.disconnected.description)
  let later = await b.connect(URL(fileURLWithPath: "/private/b/App.swift"))
  #expect(await endpoint.attach(later) == nil)
}

#if !SWIFT_PACKAGE
  private struct ScreenReplyGate {
    let worker: URL
    var wait: URL { worker.appendingPathExtension("wait") }
    var held: URL { worker.appendingPathExtension("held") }

    init() throws {
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      worker = folder.appendingPathComponent("preview")
      let fixture = URL(fileURLWithPath: "tests/fixtures/unresponsive-worker.sh")
      try FileManager.default.createSymbolicLink(at: worker, withDestinationURL: fixture)
      try FileManager.default.createSymbolicLink(
        at: worker.appendingPathExtension("worker"), withDestinationURL: shakerBinary)
    }

    func remove() { try? FileManager.default.removeItem(at: worker.deletingLastPathComponent()) }
  }

  @MainActor private func retireDuringReset(
    _ endpoint: DesktopEditorEndpoint, gate: ScreenReplyGate,
    session: AgentSession, screen: EditorScreen, revision: String,
    replacement: EditorConnection?, replacementScreen: EditorScreen
  ) async throws {
    let token = screen.current?.preview
    let bytes = try JSONSerialization.data(withJSONObject: [
      "jsonrpc": "2.0", "id": 99, "method": "tools/call",
      "params": ["name": "run", "arguments": ["revision": revision, "reset": true]] as Object,
    ] as Object)
    // A warm response can otherwise arrive before the first Task.yield().
    try Data().write(to: gate.wait)
    defer { try? FileManager.default.removeItem(at: gate.held) }
    let operation = Task { try await session.receive(bytes) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !FileManager.default.fileExists(atPath: gate.held.path), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(FileManager.default.fileExists(atPath: gate.held.path))
    try #require(screen.busy)
    if let replacement { endpoint.attach(replacement, screen: replacementScreen) }
    else { endpoint.disconnect() }
    try FileManager.default.removeItem(at: gate.wait)
    let reply = try #require(try await operation.value)
    let payload = try #require(JSONSerialization.jsonObject(with: reply) as? Object)
    let result = try #require(payload["result"] as? Object)
    #expect(result["isError"] as? Bool == true)
    #expect(screen.current?.preview == token)
    #expect(replacementScreen.current == nil)
  }

  @Test func desktopEndpointRevokesInFlightWorkAndPreviewTokens() async throws {
    let source = try String(contentsOfFile: "tests/fixtures/swiftui/TapState.swift", encoding: .utf8)
    let draft = SourceDraft(source)
    let host = DraftHost(), other = DraftHost()
    await host.use(draft)
    await other.use(draft)
    let path = URL(fileURLWithPath: "/never-opened/Counter.swift")
    let gate = try ScreenReplyGate()
    defer { gate.remove() }
    let screen = await EditorScreen(executable: gate.worker) { _ in }
    let another = await EditorScreen(executable: shakerBinary) { _ in }
    let endpoint = await DesktopEditorEndpoint(preview: true)
    let session = AgentSession(desktop: endpoint)
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    await endpoint.attach(host.connect(path), screen: screen)
    let revision = try await counterRevision(session)
    let zero = try fields(await tool(session, "run", ["revision": revision]))
    #expect(zero["revision"] as? String == revision)
    let one = try fields(await tool(session, "tap", verifyCounter(zero, 0)))
    let oldTap = try verifyCounter(one, 1)
    let next = await other.connect(path)
    try await retireDuringReset(endpoint, gate: gate, session: session, screen: screen, revision: revision,
                                replacement: next, replacementScreen: another)
    let latest = try fields(await tool(session, "inspect"))
    #expect(latest["active"] == nil)
    let rejected = try await tool(session, "run", ["revision": revision])
    #expect(rejected["isError"] as? Bool == true)
    // Reattaching the original window with its working human preview must
    // issue fresh action tokens, even though the underlying screen survives.
    await endpoint.attach(host.connect(path), screen: screen)
    let stale = try await tool(session, "tap", oldTap)
    #expect(stale["isError"] as? Bool == true)
    let reopened = try fields(await tool(session, "inspect"))
    let active = try #require(reopened["active"] as? Object)
    let current = try #require(reopened["revision"] as? String)
    #expect(active["revision"] as? String == current && current != revision)
    let two = try fields(await tool(session, "tap", verifyCounter(active, 1)))
    _ = try verifyCounter(two, 2)
    try await retireDuringReset(endpoint, gate: gate, session: session, screen: screen, revision: current,
                                replacement: nil, replacementScreen: another)
    #expect(await screen.current?.screen.state["count"] == .integer(2))
    #expect(await host.draft.text == source)
    #expect(await other.draft.text == source)
  }
#endif

@Test func editorSharesUnsavedSourceAndRevokesAccess() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
  try Data("saved".utf8).write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  let host = DraftHost()
  let connection = await host.connect(url)
  let session = AgentSession(editor: connection)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let list = try await request(session, "tools/list")
  let tools = try #require((list["result"] as? Object)?["tools"] as? [Object])
  #expect(tools.compactMap { $0["name"] as? String } == ["inspect", "replace_source"])
  await host.type("unsaved")
  let first = try fields(await tool(session, "inspect"))
  #expect(first["source"] as? String == "unsaved")
  #expect(first["file"] as? String == url.lastPathComponent)
  let base = try #require(first["revision"] as? String)
  await host.type("human")
  let stale = try await tool(session, "replace_source", ["revision": base, "source": "lost"])
  #expect(stale["isError"] as? Bool == true)
  let second = try fields(await tool(session, "inspect"))
  #expect(second["source"] as? String == "human")
  let current = try #require(second["revision"] as? String)
  let badPath = try await request(session, "tools/call", [
    "name": "replace_source", "arguments": ["revision": current, "source": "bad", "path": "Other.swift"],
  ])
  #expect(badPath["error"] != nil)
  let badNull = try await tool(session, "replace_source", ["revision": current, "source": "a\0b"])
  #expect(badNull["isError"] as? Bool == true)
  let edit = try fields(await tool(session, "replace_source", ["revision": current, "source": "agent"]))
  let edited = try #require(edit["revision"] as? String)
  #expect(edited != current)
  #expect(await host.draft.text == "agent")
  #expect(try Data(contentsOf: url) == Data("saved".utf8))
  await host.undo()
  #expect(await host.draft.text == "human")
  let old = try await tool(session, "replace_source", ["revision": current, "source": "lost"])
  #expect(old["isError"] as? Bool == true)
  await host.undo()
  #expect(await host.draft.text == "saved")
  await host.redo()
  await host.redo()
  #expect(await host.draft.text == "agent")
  let latest = try fields(await tool(session, "inspect"))
  let revision = try #require(latest["revision"] as? String)
  await connection.disconnect()
  await host.type("private")
  let denied = try await tool(session, "inspect")
  #expect(denied["isError"] as? Bool == true)
  let write = try await tool(session, "replace_source", ["revision": revision, "source": "lost"])
  #expect(write["isError"] as? Bool == true)
  #expect(await host.draft.text == "private")
  #expect(try Data(contentsOf: url) == Data("saved".utf8))
}

#if !SWIFT_PACKAGE
  @Test func editorAndMCPOperateOneRunningScreen() async throws {
    let source = try String(contentsOfFile: "tests/fixtures/swiftui/TapState.swift", encoding: .utf8)
    let host = DraftHost()
    await host.type(source)
    let connection = await host.connect(URL(fileURLWithPath: "/never-read/Counter.swift"))
    let preview = await EditorScreen(executable: shakerBinary) { _ in }
    let session = AgentSession(editor: connection, screen: preview)
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    let first = try await counterRevision(session)
    let zero = try fields(await tool(session, "run", ["revision": first]))
    let tap = try verifyCounter(zero, 0)
    let token = try #require(tap["preview"] as? String)
    let button = try #require(tap["id"] as? String)
    let human = try await preview.tap(connection, preview: token, id: button)
    #expect(human.screen.state["count"] == .integer(1))
    let stale = try await tool(session, "tap", tap)
    #expect(stale["isError"] as? Bool == true)
    let inspected = try fields(await tool(session, "inspect"))
    let active = try #require(inspected["active"] as? Object)
    let one = try verifyCounter(active, 1)
    #expect(one["preview"] as? String == human.preview)
    let two = try fields(await tool(session, "tap", one))
    _ = try verifyCounter(two, 2)
    #expect(await preview.current?.screen.state["count"] == .integer(2))
    let changed = source.replacingOccurrences(of: "+= 1", with: "+= 3")
    _ = try fields(await tool(session, "replace_source", ["revision": first, "source": changed]))
    let rejected = try await tool(session, "run", ["revision": first])
    #expect(rejected["isError"] as? Bool == true)
    let second = try await counterRevision(session)
    let next = try await preview.run(connection, revision: second)
    #expect(next.screen.state["count"] == .integer(2))
    await host.type("import SwiftUI\nfunc broken(")
    let broken = try await counterRevision(session)
    let failure = try await tool(session, "run", ["revision": broken])
    #expect(failure["isError"] as? Bool == true)
    let again = try #require(next.screen.buttons.first?.id)
    let five = try fields(await tool(session, "tap", ["preview": next.preview, "id": again]))
    _ = try verifyCounter(five, 5)
    #expect(five["revision"] as? String == second)
    await connection.disconnect()
    let refused = try await tool(session, "run", ["revision": broken])
    #expect(refused["isError"] as? Bool == true)
    #expect(await preview.current?.screen.state["count"] == .integer(5))
  }
#endif

@Test func desktopEditsAreSmallExactAndUndoableAcrossSourcePages() async throws {
  let host = DraftHost()
  let connection = await host.connect(URL(fileURLWithPath: "/not-read/Counter.swift"))
  let session = AgentSession(editor: connection)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let prefix = String(repeating: "x", count: 8191)
  let suffix = "🧊\r\n// é e\u{301} aaa\r\ncount += 1\r\n"
  let original = prefix + suffix
  await host.type(original)
  let first = try fields(await tool(session, "inspect"))
  #expect(first["source"] as? String == prefix)
  #expect(first["requiresMatch"] as? Bool == true)
  let base = try #require(first["revision"] as? String)
  let cursor = try #require(first["nextCursor"] as? String)
  let rest = try fields(await tool(session, "inspect", ["cursor": cursor]))
  #expect(rest["source"] as? String == suffix)
  #expect(rest["nextCursor"] == nil)
  let partial = try await tool(session, "replace_source", ["revision": base, "source": prefix])
  #expect(partial["isError"] as? Bool == true)
  for invalid in ["", "nothing", "aa", "x"] {
    let rejected = try await tool(session, "replace_source", ["revision": base, "match": invalid, "source": "lost"])
    #expect(rejected["isError"] as? Bool == true)
  }
  let edited = try fields(await tool(session, "replace_source", [
    "revision": base, "match": "count += 1", "source": "count += 3",
  ]))
  let expected = original.replacingOccurrences(of: "count += 1", with: "count += 3")
  #expect(await host.draft.text.utf8.elementsEqual(expected.utf8))
  #expect(edited["source"] == nil)
  let stale = try await tool(session, "inspect", ["cursor": cursor])
  #expect(stale["isError"] as? Bool == true)
  await host.undo()
  #expect(await host.draft.text.utf8.elementsEqual(original.utf8))
  let inspectAfterUndo = try await tool(session, "inspect", ["cursor": cursor])
  #expect(inspectAfterUndo["isError"] as? Bool == true)
}

private let inspectorDraft = """
@Editable struct Lamp {
  @Editable(value: 3, range: 0...9) var power: Int
  @Editable(value: "café") var label: String
  @Editable(value: false) var enabled: Bool
}
#Editor("Desk") { Lamp(power: 5) }
#Editor("Desk") { Lamp() }
#Editor("Elsewhere") { External() }
"""

@Test(arguments: [false, true])
func desktopInspectsAndEditsOnlyLocalInstances(preview: Bool) async throws {
  let endpoint = await DesktopEditorEndpoint(preview: preview)
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let listing = try await request(session, "tools/list")
  let tools = try #require((listing["result"] as? Object)?["tools"] as? [Object])
  let schemas = tools.prefix(2).compactMap { $0["inputSchema"] as? Object }
  #expect(schemas.count == 2)
  for schema in schemas {
    #expect(Set(schema.keys) == ["type", "properties", "required", "additionalProperties"])
  }
  #expect((tools.first?["description"] as? String)?.contains(#"{"view":"editors"}"#) == true)
  #expect((tools[1]["description"] as? String)?.contains(#""field":"radius""#) == true)
  let host = DraftHost()
  let file = URL(fileURLWithPath: "/private/session/Light.swift")
  await host.use(SourceDraft(inspectorDraft))
  let connection = await host.connect(file)
  let id = try #require(await endpoint.attach(connection))
  let inspect = ["view": "editors"]
  let projection = try fields(await tool(session, "inspect", inspect))
  #expect(projection["source"] == nil && projection["active"] == nil && projection["liveFunction"] == nil)
  #expect(projection["file"] as? String == "Light.swift")
  let revision = try #require(projection["revision"] as? String)
  let sites = try #require(projection["editors"] as? [Object])
  try #require(sites.count == 2)
  #expect(sites.compactMap { $0["line"] as? Int } == [6, 7])
  #expect(sites.compactMap { $0["model"] as? String } == ["Lamp", "Lamp"])
  let editable = try #require(sites.first?["fields"] as? [Object])
  #expect(editable.compactMap { $0["type"] as? String } == ["Int", "String", "Bool"])
  #expect(editable.compactMap { $0["value"] as? String } == ["5", "café", "false"])
  #expect(editable.compactMap { $0["overridden"] as? Bool } == [true, false, false])
  #expect(editable.first?["minimum"] as? Int == 0)
  #expect(editable.first?["maximum"] as? Int == 9)
  let first = try #require(sites[0]["id"] as? String)
  let second = try #require(sites[1]["id"] as? String)
  #expect(first != second)
  func edit(_ site: String, _ field: String, _ value: String?, at version: String) async throws -> Object {
    var args: Object = ["revision": version, "site": site, "field": field]
    if let value { args["value"] = value } else { args["clear"] = true }
    return try await tool(session, "replace_source", args)
  }
  for (site, field, value) in [(first, "power", "10"), (first, "power", "3+1"),
                              (first, "enabled", "yes"), (first, "label", "\0"),
                              (second, "missing", "1"), ("missing", "power", "3")] {
    let result = try await edit(site, field, value, at: revision)
    #expect(result["isError"] as? Bool == true)
  }
  for value: String? in [nil, "3"] {
    let unchanged = try fields(await edit(second, "power", value, at: revision))
    #expect(unchanged["revision"] as? String == revision)
    #expect(unchanged["changed"] as? Bool == false)
  }
  #expect(await host.writes == 0)
  let changed = try fields(await edit(second, "power", "6", at: revision))
  let next = try #require(changed["revision"] as? String)
  #expect(next != revision)
  #expect(changed["changed"] as? Bool == true)
  let expected = inspectorDraft.replacingOccurrences(of: "Lamp()", with: "Lamp(power: 6)")
  #expect(await host.draft.text == expected)
  #expect(try await edit(first, "power", "4", at: revision)["isError"] as? Bool == true)
  let restored = try fields(await edit(second, "power", nil, at: next))
  let current = try #require(restored["revision"] as? String)
  #expect(await host.draft.text == inspectorDraft)
  let label = "cafe\u{301}\"\\(foo)\r\n🔆"
  let renamed = try fields(await edit(first, "label", label, at: current))
  let latest = try #require(renamed["revision"] as? String)
  let updated = try fields(await tool(session, "inspect", inspect))
  let newSites = try #require(updated["editors"] as? [Object])
  let controls = try #require(newSites.first?["fields"] as? [Object])
  let value = try #require(controls.first { $0["name"] as? String == "label" }?["value"] as? String)
  #expect(value.utf8.elementsEqual(label.utf8))
  #expect(await host.writes == 3)
  await host.undo()
  #expect(await host.draft.text == inspectorDraft)
  #expect(try await edit(first, "label", "", at: latest)["isError"] as? Bool == true)
  await host.redo()
  let beforeSwitch = try fields(await tool(session, "inspect", inspect))
  let prior = try #require(beforeSwitch["revision"] as? String)
  await endpoint.detach(id)
  #expect(try await tool(session, "inspect", inspect)["isError"] as? Bool == true)
  _ = await endpoint.attach(host.connect(file))
  #expect(try await edit(first, "label", "", at: prior)["isError"] as? Bool == true)
  await endpoint.disconnect()
  #expect(try await edit(first, "label", "more", at: prior)["isError"] as? Bool == true)
}

@Test func desktopEditorFormsAreDisjointAndDesktopOnly() async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  await host.use(SourceDraft(inspectorDraft))
  let connection = await host.connect(URL(fileURLWithPath: "/secret/Light.swift"))
  _ = await endpoint.attach(connection)
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let before = try fields(await tool(session, "inspect"))
  let rev = try #require(before["revision"] as? String)
  let selectors = ["revision": rev, "site": "site-1", "field": "power"]
  let invalid: [Object] = [
    [:], ["value": true], ["value": 4], ["clear": false], ["clear": 1], ["clear": "true"],
    ["source": "unsafe"], ["match": "Lamp", "value": "4"], ["value": "4", "clear": true],
    ["pin": 1], ["pin": false], ["pin": "true"], ["pin": true, "clear": true], ["pin": true, "value": "3"],
    ["value": "4", "source": "unsafe"], ["value": "4", "path": "Sibling.swift"],
  ]
  for extra in invalid {
    let args = extra.merging(selectors) { $1 }
    let reply = try await request(session, "tools/call", ["name": "replace_source", "arguments": args])
    #expect((reply["error"] as? Object)?["code"] as? Int == -32602)
  }
  for extra in [["view": "all"], ["view": "editors", "cursor": "page"], ["view": "editors", "path": "Other.swift"]] {
    let reply = try await request(session, "tools/call", ["name": "inspect", "arguments": extra])
    #expect((reply["error"] as? Object)?["code"] as? Int == -32602)
  }
  let direct = AgentSession(editor: connection)
  _ = try await request(direct, "initialize", ["protocolVersion": "2025-11-25"])
  let reply = try await request(direct, "tools/call", ["name": "inspect", "arguments": ["view": "editors"]])
  #expect((reply["error"] as? Object)?["code"] as? Int == -32602)
  #expect(await host.writes == 0)
}

@Test func desktopEditorViewIsBounded() async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  let connection = await host.connect(URL(fileURLWithPath: "/private/Light.swift"))
  _ = await endpoint.attach(connection)
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let instances = String(repeating: "\n#Editor { Lamp() }", count: 45)
  for source in [inspectorDraft + instances, inspectorDraft + String(repeating: " ", count: 1_048_576)] {
    await host.use(SourceDraft(source))
    let page = try fields(await tool(session, "inspect"))
    let revision = try #require(page["revision"] as? String)
    let editors = try await tool(session, "inspect", ["view": "editors"])
    #expect(editors["isError"] as? Bool == true)
    let change = try await tool(session, "replace_source", [
      "revision": revision, "site": "site-1", "field": "power", "value": "4",
    ])
    #expect(change["isError"] as? Bool == true)
  }
  #expect(await host.writes == 0)
}

@Test func desktopPinsAnInheritedValueUntilCleared() async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  await host.use(SourceDraft(inspectorDraft))
  _ = await endpoint.attach(host.connect(URL(fileURLWithPath: "/private/Light.swift")))
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  func read(_ value: String, overridden: Bool) async throws -> Object {
    let view = try fields(await tool(session, "inspect", ["view": "editors"]))
    let sites = try #require(view["editors"] as? [Object])
    let site = try #require(sites.last)
    let controls = try #require(site["fields"] as? [Object])
    #expect(controls.first?["value"] as? String == value)
    #expect(controls.first?["overridden"] as? Bool == overridden)
    return ["revision": try #require(view["revision"] as? String),
            "site": try #require(site["id"] as? String), "field": "power"]
  }
  func apply(_ target: Object, _ key: String, _ value: Any, changed: Bool) async throws {
    let args = target.merging([key: value]) { $1 }
    let response = try fields(await tool(session, "replace_source", args))
    #expect(response["changed"] as? Bool == changed)
  }
  let inherited = try await read("3", overridden: false)
  try await apply(inherited, "value", "3", changed: false)
  try await apply(inherited, "pin", true, changed: true)
  let pinned = try await read("3", overridden: true)
  try await apply(pinned, "pin", true, changed: false)
  try await apply(pinned, "value", "3", changed: false)
  #expect(await host.writes == 1)
  let actual = await host.draft.text
  let revised = actual.replacingOccurrences(of: "value: 3", with: "value: 8")
  await host.type(revised)
  let adjusted = try await read("3", overridden: true)
  try await apply(adjusted, "clear", true, changed: true)
  _ = try await read("8", overridden: false)
  await host.undo()
  _ = try await read("3", overridden: true)
  #expect(await host.draft.text == revised)
  await host.undo()
  await host.undo()
  _ = try await read("3", overridden: false)
  #expect(await host.draft.text == inspectorDraft)
}

@Test func listingAnInstalledToolRequiresALinkedRuntimeForAvailability() throws {
  let files = FileManager.default
  let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let module = folder.appendingPathComponent("Resources/PhotoTools/Tint.wasm")
  try files.createDirectory(at: module.deletingLastPathComponent(), withIntermediateDirectories: true)
  defer { try? files.removeItem(at: folder) }
  try Data("import PackageDescription".utf8).write(to: folder.appendingPathComponent("Package.swift"))
  let manifest = """
  import ShakerEditorDescription
  let editors = EditorConfiguration(editors: [.image], tools: [
    .liveTrace,
    .tool("Tint", product: "PhotoTools", type: "Tint", input: "RGBImage", output: "RGBImage")
  ])
  """
  try Data(manifest.utf8).write(to: folder.appendingPathComponent("Editor.swift"))
  let missing = try AssetTools.list(in: folder)
  #expect(missing.map(\.available) == [true, false])
  // Listing reads the inventory. It must not execute a provider to discover it.
  try Data([0, 97, 115, 109, 1, 0, 0, 0]).write(to: module)
  let installed = try AssetTools.list(in: folder)
  #expect(installed.map(\.id) == ["Shaker.LiveTrace", "PhotoTools.Tint"])
  #expect(installed.map(\.needsApproval) == [false, true])
  #if SWIFT_PACKAGE
    #expect(installed.map(\.available) == [true, false])
  #else
    #expect(installed.map(\.available) == [true, true])
  #endif
}

@Test func assetToolsReadOneSnapshotAndNeverTakeAnOutputPath() async throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let selected = folder.appendingPathComponent("Test.wav")
  let wave = try AudioInput.tone(frequency: 440, duration: 0.1, wave: .sine).render([]).wav()
  try wave.write(to: selected)
  let selection = try AssetTools(selected: selected)
  let session = AgentSession(asset: selection)
  try Data("changed".utf8).write(to: selected)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let info = try fields(await tool(session, "inspect"))
  let choices = try #require(info["tools"] as? [Object])
  #expect(choices.compactMap { $0["id"] as? String } == ["Shaker.ReconstructSound"])
  let args: Object = ["id": "Shaker.ReconstructSound", "format": "wav", "settings": ["level": "2"]]
  let answer = try fields(await tool(session, "process_tool", args))
  #expect(answer["exact"] as? Bool == true)
  #expect(answer["matchPercent"] as? Double == 100)
  let bytes = try #require(answer["base64"] as? String)
  #expect(Data(base64Encoded: bytes) == wave)
  var denied = args
  denied["path"] = "Other.wav"
  let response = try await request(session, "tools/call", ["name": "process_tool", "arguments": denied])
  #expect(response["error"] != nil)
  denied = args
  denied["settings"] = ["level": "3"]
  #expect(try await tool(session, "process_tool", denied)["isError"] as? Bool == true)
  #expect(try Data(contentsOf: selected) == Data("changed".utf8))
  let link = folder.appendingPathComponent("Link.wav")
  try FileManager.default.createSymbolicLink(at: link, withDestinationURL: selected)
  #expect(throws: (any Error).self) { try AssetTools(selected: link) }
}

@Test func desktopMediaHasOneUndoAndRetiresStaleSettings() async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  let source = try MediaDocument.image(.init(source: .gradient(width: 12, height: 11, first: 0, last: 0xffffff))).swiftSource()
  await host.use(SourceDraft(source))
  let connection = await host.connect(URL(fileURLWithPath: "/Art.swift"))
  let id = try #require(await endpoint.attach(connection, tools: { ["Shaker.LiveTrace"] }))
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let info = try fields(await tool(session, "inspect", ["view": "tools"]))
  let available = try #require(info["tools"] as? [Object])
  #expect(available.first?["id"] as? String == "Shaker.LiveTrace")
  let revision = try #require(info["revision"] as? String)
  let args: Object = ["revision": revision, "action": "live", "tool": "Shaker.LiveTrace",
                      "settings": ["colors": "3"]]
  let next = try fields(await tool(session, "replace_source", args))
  #expect(next["revision"] as? String != revision)
  #expect(await host.draft.text.contains("colors: 3"))
  #expect(try await tool(session, "replace_source", args)["isError"] as? Bool == true)
  #expect(await host.writes == 1)
  await host.undo()
  #expect(await host.draft.text == source)
  await endpoint.detach(id)
  #expect(try await tool(session, "inspect", ["view": "tools"])["isError"] as? Bool == true)
}

// The desktop transport never carries a complete drawing. Exercise a worst-case
// valid source with long coordinates, then page, persist, reopen and undo it.
@Test func desktopFreezesMaximumDrawingBeyondMessageSize() async throws {
  let x = Double.leastNormalMagnitude
  let y = x.nextUp.nextUp
  let commands: [VectorCommand] = [.move(x, y)]
    + Array(repeating: .quad(x, y, y, x), count: VectorImage.commandLimit - 2) + [.close]
  let drawing = VectorImage(width: 4096, height: 192, paths: [.init(fill: 0xffffff, commands: commands)])
  let recipe = ImageRecipe(source: .vector(drawing))
  let source = try MediaDocument.image(recipe).swiftSource()
  #expect(source.utf8.count > AgentSession.maxRequest)
  let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
    .appendingPathComponent(UUID().uuidString + ".swift")
  try Data(source.utf8).write(to: url, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: url) }
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  await host.use(SourceDraft(source))
  let connection = await host.connect(url)
  let id = try #require(await endpoint.attach(connection, tools: { ["Shaker.LiveTrace"] }))
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let info = try fields(await tool(session, "inspect", ["view": "tools"]))
  let revision = try #require(info["revision"] as? String)
  let saved = try fields(await tool(session, "replace_source", ["revision": revision, "action": "freeze"]))
  let page = try fields(await tool(session, "inspect"))
  #expect(page["revision"] as? String == saved["revision"] as? String)
  #expect(page["nextCursor"] is String)
  let frozen = await host.draft.text
  #expect(frozen.utf8.count <= 8 * 1024 * 1024)
  var file = try ProjectFile(opening: url)
  file.draft = Data(frozen.utf8)
  try file.save()
  let reopened = try ProjectFile(opening: url)
  let document = try MediaDocument(swiftSource: String(decoding: reopened.draft, as: UTF8.self))
  let intact = try document == .image(recipe.freeze())
  #expect(intact)
  #expect(await host.writes == 1)
  await host.undo()
  let restored = await host.draft.text.utf8.elementsEqual(source.utf8)
  #expect(restored)
  await endpoint.detach(id)
}

// Change the host grant exactly when the action rechecks it before writing.
// No timer, long computation or test hook in production is needed.
@MainActor private final class MediaGrant {
  var reads = 0
  func read(_ change: String, endpoint: DesktopEditorEndpoint, next: EditorConnection) -> Set<String> {
    reads += 1
    if reads == 2 {
      switch change {
      case "disconnect": endpoint.disconnect()
      case "switch": endpoint.attach(next, tools: { ["Shaker.LiveTrace"] })
      default: return []
      }
    }
    return ["Shaker.LiveTrace"]
  }
}

@Test(arguments: ["disconnect", "switch", "disable"])
func desktopRechecksMediaAuthorityBeforeCommit(_ change: String) async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let first = DraftHost(), second = DraftHost()
  let draft = SourceDraft(try MediaDocument.image(ImageRecipe()).swiftSource())
  // Even the same underlying draft revision does not authorize another attachment.
  await first.use(draft)
  await second.use(draft)
  let old = await first.connect(URL(fileURLWithPath: "/A/Art.swift"))
  let next = await second.connect(URL(fileURLWithPath: "/B/Art.swift"))
  let grant = MediaGrant()
  _ = await endpoint.attach(old, tools: { grant.read(change, endpoint: endpoint, next: next) })
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  let info = try fields(await tool(session, "inspect"))
  let revision = try #require(info["revision"] as? String)
  let args: Object = ["revision": revision, "action": "freeze"]
  #expect(try await tool(session, "replace_source", args)["isError"] as? Bool == true)
  #expect(await grant.reads == 2)
  if change == "switch" {
    #expect(try await tool(session, "replace_source", args)["isError"] as? Bool == true)
    let active = try fields(await tool(session, "inspect", ["view": "tools"]))
    #expect(active["revision"] as? String != revision)
  }
  #expect(await first.writes == 0)
  #expect(await second.writes == 0)
  await endpoint.disconnect()
}

@Test func desktopRequiresMatchingRegistrationAndNoImplicitResourceReads() async throws {
  let endpoint = await DesktopEditorEndpoint(preview: false)
  let host = DraftHost()
  let original = ImageRecipe(source: .resource("Resources/Art.bmp"))
  await host.use(SourceDraft(try MediaDocument.image(original).swiftSource()))
  let session = AgentSession(desktop: endpoint)
  _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
  for allowed: Set<String> in [[], ["Shaker.ReconstructSound"], ["Shaker.LiveTrace"]] {
    let connection = await host.connect(URL(fileURLWithPath: "/Art.swift"))
    _ = await endpoint.attach(connection, tools: { allowed })
    let info = try fields(await tool(session, "inspect"))
    let revision = try #require(info["revision"] as? String)
    let view = try await tool(session, "inspect", ["view": "tools"])
    let args: Object = ["revision": revision, "action": "live", "tool": "Shaker.LiveTrace"]
    if allowed.contains("Shaker.LiveTrace") {
      let choices = try #require(try fields(view)["tools"] as? [Object])
      #expect(choices.first?["actions"] as? [String] == ["live"])
      for action in ["freeze", "flatten"] {
        let denied = try await tool(session, "replace_source", ["revision": revision, "action": action])
        #expect(denied["isError"] as? Bool == true)
      }
      _ = try fields(await tool(session, "replace_source", args))
    } else {
      #expect(view["isError"] as? Bool == true)
      #expect(try await tool(session, "replace_source", args)["isError"] as? Bool == true)
    }
  }
  #expect(await host.writes == 1)
  let edited = try MediaDocument(swiftSource: await host.draft.text)
  #expect(edited == .image(try original.tracing(.init(), at: 0)))
  await endpoint.disconnect()
}

@Test func assetResultPagesStayWithinTheirGrantAndLastSuccessfulRun() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let file = root.appendingPathComponent("Art.swift")
  let bmp = root.appendingPathComponent("Photo.bmp")
  let source = try MediaDocument.image(ImageRecipe()).swiftSource()
  try Data(source.utf8).write(to: file)
  // A 320 × 240 RGB bitmap produces two result pages.
  let image = try ImageInput.gradient(width: 320, height: 240, first: 0, last: 0xffffff).render([])
  try image.bmp().write(to: bmp)
  let asset = AgentSession(asset: try AssetTools(selected: bmp))
  let selected = try AgentSession(url: file, executable: shakerBinary)
  let host = DraftHost()
  await host.use(SourceDraft(source))
  let direct = AgentSession(editor: await host.connect(file))
  let endpoint = await DesktopEditorEndpoint(preview: false)
  _ = await endpoint.attach(host.connect(file), tools: { ["Shaker.LiveTrace"] })
  let desktop = AgentSession(desktop: endpoint)
  let run: Object = ["id": "Shaker.LiveTrace", "format": "bmp"]
  for session in [asset, selected, direct, desktop] {
    _ = try await request(session, "initialize", ["protocolVersion": "2025-11-25"])
    var invalid: [(String, Object)] = []
    if session !== desktop {
      invalid.append(("inspect", ["view": "tools"]))
      invalid.append(("replace_source", ["revision": "invalid", "action": "freeze"]))
    }
    if session !== asset {
      invalid.append(("process_tool", run))
      invalid.append(("read_result", ["cursor": "invalid"]))
    }
    for (name, args) in invalid {
      let reply = try await request(session, "tools/call", ["name": name, "arguments": args])
      #expect((reply["error"] as? Object)?["code"] as? Int == -32602)
    }
  }
  let first = try fields(await tool(asset, "process_tool", run))
  let cursor = try #require(first["nextCursor"] as? String)
  var bad = run
  bad["settings"] = ["colors": "0"]
  #expect(try await tool(asset, "process_tool", bad)["isError"] as? Bool == true)
  let second = try fields(await tool(asset, "read_result", ["cursor": cursor]))
  let start = try #require(first["base64"] as? String)
  let end = try #require(second["base64"] as? String)
  var restored = try #require(Data(base64Encoded: start))
  #expect(second["offset"] as? Int == restored.count)
  #expect(second["nextCursor"] == nil)
  restored += try #require(Data(base64Encoded: end))
  let identical = try restored == TraceSettings().trace(image).render().bmp()
  #expect(identical)
  _ = try fields(await tool(asset, "process_tool", run))
  #expect(try await tool(asset, "read_result", ["cursor": cursor])["isError"] as? Bool == true)
  #expect(await host.writes == 0)
  #expect(try Data(contentsOf: file) == Data(source.utf8))
  await endpoint.disconnect()
}
