import Foundation
import ShakerAutomation
import ShakerMCP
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
    #expect(frame["title"] as? String == "Counter")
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
    let source = try String(contentsOfFile: "shared/sample_sources/Counter.swift", encoding: .utf8)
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
  func connect(_ url: URL) -> EditorConnection {
    EditorConnection(file: url, read: { self.draft }, write: { self.draft = $0 })
  }
  func type(_ value: String) { draft.type(value) }
  func undo() { draft.undo() }
  func redo() { draft.redo() }
}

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
    let source = try String(contentsOfFile: "shared/sample_sources/Counter.swift", encoding: .utf8)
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
