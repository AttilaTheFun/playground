import Foundation
import ShakerAutomation
import ShakerDocument
import ShakerWorkspace

struct ToolError: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

/// One session owns one entry or follows a foreground desktop editor.
/// Tool arguments never supply filesystem paths.
/// The opaque revision identifies exactly the bytes the caller last read.
public actor AgentSession {
  public static let maxRequest = 1024 * 1024
  public static let versions = ["2025-11-25", "2025-06-18", "2024-11-05"]
  private typealias Object = [String: Any]
  private var project: ProjectFile?
  private var asset: AssetTools?
  private var assetResult: ToolResultPages?
  private var processingAsset = false
  private let editor: EditorConnection?
  private let editorScreen: EditorScreen?
  private let desktop: DesktopEditorEndpoint?
  private var revision = UUID().uuidString
  private var initialized = false

  private let worker: SceneWorker?
  private let player: GamePlayer?
  private let linkPlayer: LinkPlayer?
  private let executable: URL?
  private var activeRevision: String?
  private var screenPreview: String?

  /// Only the selected in-memory asset and the approved tool are available.
  public init(asset: AssetTools) {
    self.asset = asset
    editor = nil
    editorScreen = nil
    desktop = nil
    executable = nil
    worker = nil
    player = nil
    linkPlayer = nil
  }

  public init(
    url: URL, executable: URL, timeout: TimeInterval = 15, games: Bool = false,
    linkPlayer: LinkPlayer? = nil
  ) throws {
    self.editor = nil
    editorScreen = nil
    desktop = nil
    self.linkPlayer = linkPlayer
    self.executable = executable
    let project = try ProjectFile(opening: url)
    self.project = project
    player = games && project.isPlayerSource ? GamePlayer(executable: executable) : nil
    worker = SceneWorker(executable: executable, timeout: timeout)
  }

  /// A live agent can share the editor's FTLS preview. It receives no
  /// filesystem selection, implicit save or publishing tools.
  public init(editor: EditorConnection, screen: EditorScreen? = nil) {
    self.editor = editor
    editorScreen = screen
    desktop = nil
    worker = nil
    executable = nil
    player = nil
    linkPlayer = nil
  }

  /// The user chooses the tool set when enabling this listener. Switching
  /// the foreground document never requires a second MCP handshake.
  public init(desktop: DesktopEditorEndpoint) {
    self.desktop = desktop
    editor = nil
    editorScreen = nil
    worker = nil
    executable = nil
    player = nil
    linkPlayer = nil
  }

  private var tools: [Object] {
    func tool(
      _ name: String, _ summary: String, _ properties: Object = [:], _ required: [String] = []
    ) -> Object {
      [
        "name": name, "description": summary,
        "annotations": ["readOnlyHint": name == "inspect", "openWorldHint": false],
        "inputSchema": [
          "type": "object", "properties": properties, "additionalProperties": false,
          "required": required,
        ] as Object,
      ]
    }
    let string = ["type": "string"]
    if asset != nil {
      return [
        tool("inspect", "List tools, fields and output formats for the selected immutable asset."),
        tool("process_tool", "Transform the selection. Return base64 bytes and any match score. Use read_result for subsequent chunks.",
             ["id": string, "format": string, "settings": [
                "type": "object", "additionalProperties": ["type": "string"]
             ] as Object], ["id", "format"]),
        tool("read_result", "Read the next base64 chunk of the most recent output.",
             ["cursor": string], ["cursor"]),
      ]
    }
    let live = editor != nil || desktop != nil
    let swift = live || project?.isSwift == true
    let read = tool(
      "inspect", !live ? "Get current revision and Swift source or scene state."
        : "Read the current draft and preview. Pass nextCursor as cursor for more source.",
      live ? ["cursor": string] : (swift ? [:] : ["path": string]))
    if swift {
      var list = desktop == nil ? [
        read,
        tool(
          "replace_source",
          !live ? "Save UTF-8 Swift source without running it."
            : "Replace one unique literal match, or omit match for a small file. The desktop editor autosaves the change to disk. Returns an undoable revision for run.",
          !live ? ["revision": string, "source": string]
            : ["revision": string, "source": string, "match": string], ["revision", "source"]),
      ] : Self.desktopTools(tool)
      if player != nil || editorScreen != nil || desktop?.preview == true {
        list.append(
          tool(
            "run",
            !live ? "Run the inspected Swift game or SwiftUI screen with FTLS. On failure keep the previous preview."
              : "Run the inspected SwiftUI draft in the shared FTLS preview. Preserve state unless reset.",
            ["revision": string, "reset": ["type": "boolean"]], ["revision"]))
        list.append(
          tool(
            "tap", "Tap a visible SwiftUI button by ID using the latest preview token.",
            ["preview": string, "id": string], ["preview", "id"]))
      }
      if player != nil {
        list.append(
          tool(
            "step",
            "Run the last good Swift game at 60 Hz. Start sends a new-game press. Omit x to release.",
            [
              "start": ["type": "boolean"],
              "frames": ["type": "integer", "minimum": 0, "maximum": 120] as Object,
              "x": ["type": "number", "minimum": 0, "maximum": 360] as Object,
            ]))
        if linkPlayer != nil {
          list.append(
            tool(
              "source_link",
              "Draft a link containing the complete Swift file from the current successful run. No upload. Review the source before sharing.",
              ["revision": string], ["revision"]))
        }
        list.append(tool("render", "Return the last good game frame as a PNG."))
      }
      return list
    }
    return [
      read,
      tool(
        "edit", "Apply a Shaker edit batch to the scene and save it atomically.",
        [
          "revision": string,
          "edits": [
            "type": "array", "items": ["type": "object"], "minItems": 1,
            "maxItems": 64,
          ] as Object,
        ], ["revision", "edits"]),
      tool("render", "Preview a PNG. Optional focus is a node path.", ["focus": string]),
      tool("export_glb", "Return the selected scene as a base64 GLB resource."),
    ]
  }

  // Keep the same two tools and grant. Only an active desktop attachment
  // can address visual controls, using the same scoped revision as raw edits.
  private static func desktopTools(_ tool: (String, String, Object, [String]) -> Object) -> [Object] {
    let string = ["type": "string"]
    let inspect = tool(
      "inspect",
      "Read the active draft and preview. Pass nextCursor as cursor for more source. "
        + #"Use {"view":"editors"} alone for same-file #Editor sites, typed fields, effective values and override flags."#,
      [
        "cursor": string,
        "view": ["type": "string", "description": "Use editors or tools without a cursor. Tools lists operations on the current media recipe."],
      ], [])
    let replace = tool(
      "replace_source",
      "Replace one unique literal match with source, or omit match for a small file. "
        + "For an instance edit, omit source and match. Use the editor view's revision, site ID and field. "
        + #"Example {"revision":"...","site":"site-1","field":"radius","value":"0.75"}. "#
        + "Choose exactly one of value, pin or clear. For media use revision and action instead, "
        + "optionally tool with settings and a zero-based index. Each edit is one Undo step.",
      [
        "revision": string, "source": string, "match": string, "site": string, "field": string,
        "tool": string, "index": string,
        "action": ["type": "string", "enum": ["live", "freeze", "unfreeze", "flatten"]] as Object,
        "settings": ["type": "object", "additionalProperties": string] as Object,
        "value": ["type": "string", "description": "Literal text such as 3.5, true or a caption. No Swift quotes."],
        "pin": ["type": "boolean", "description": "Send true to keep the inherited value when the default changes."],
        "clear": ["type": "boolean", "description": "Send true to remove the override and inherit the default."],
      ], ["revision"])
    return [inspect, replace]
  }

  private func validDesktopForm(_ name: String, _ args: Object) -> Bool {
    guard desktop != nil else { return true }
    switch name {
    case "inspect":
      return args["view"] == nil || (["editors", "tools"].contains(args["view"] as? String ?? "") && args["cursor"] == nil)
    case "replace_source":
      if args["action"] != nil {
        return Set(args.keys).isSubset(of: ["revision", "action", "tool", "index", "settings"])
          && (args["settings"] == nil || args["settings"] is [String: String])
          && (args["tool"] != nil || (args["settings"] == nil && args["index"] == nil))
      }
      guard args["tool"] == nil, args["index"] == nil, args["settings"] == nil else { return false }
      if args["source"] != nil {
        return Set(args.keys).isSubset(of: ["revision", "source", "match"])
      }
      guard args["site"] != nil, args["field"] != nil, args["match"] == nil else { return false }
      if args["value"] != nil { return args["clear"] == nil && args["pin"] == nil }
      guard (args["pin"] == nil) != (args["clear"] == nil),
            let flag = args["pin"] ?? args["clear"],
            let json = try? JSONSerialization.data(withJSONObject: flag, options: .fragmentsAllowed)
      else { return false }
      return (try? JSONDecoder().decode(Bool.self, from: json)) == true
    default: return true
    }
  }

  public func receive(_ bytes: Data) async throws -> Data? {
    func response(_ id: Any, _ key: String, _ result: Object) throws -> Data {
      try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, key: result])
    }
    func fault(_ code: Int, _ message: String, id: Any = NSNull()) throws -> Data {
      try response(id, "error", ["code": code, "message": message])
    }
    guard bytes.count <= Self.maxRequest,
      let value = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed])
    else {
      return try fault(-32700, "Parse error")
    }
    guard let request = value as? Object, request["jsonrpc"] as? String == "2.0",
      let method = request["method"] as? String
    else { return try fault(-32600, "Invalid Request") }
    guard let id = request["id"] else { return nil }
    guard id is String || id is Int else { return try fault(-32600, "Invalid id") }
    let params = request["params"] as? Object ?? [:]
    let result: Object
    switch method {
    case "initialize":
      guard let requested = params["protocolVersion"] as? String else {
        return try fault(-32602, "Expected protocolVersion", id: id)
      }
      initialized = true
      result = [
        "protocolVersion": Self.versions.contains(requested) ? requested : Self.versions[0],
        "capabilities": ["tools": ["listChanged": false]],
        "serverInfo": ["name": "shaker", "version": "1"],
      ]
    case "ping": result = [:]
    case "tools/list" where !initialized, "tools/call" where !initialized:
      return try fault(-32002, "Call initialize first", id: id)
    case "tools/list": result = ["tools": tools]
    case "tools/call":
      guard let name = params["name"] as? String,
        let tool = tools.first(where: { $0["name"] as? String == name }),
        let schema = tool["inputSchema"] as? Object,
        let fields = schema["properties"] as? Object,
        let required = schema["required"] as? [String],
        let args = (params["arguments"] ?? Object()) as? Object,
        Set(args.keys).isSubset(of: fields.keys), Set(required).isSubset(of: args.keys),
        validDesktopForm(name, args),
        args.allSatisfy({
          name == "step" || (name == "replace_source" && ["clear", "pin"].contains($0.key)) || (name == "run" && $0.key == "reset")
            || (["process_tool", "replace_source"].contains(name) && $0.key == "settings" && $0.value is [String: String])
            || ($0.key == "edits" ? $0.value is [Object] : $0.value is String)
        })
      else { return try fault(-32602, "Unknown tool or invalid arguments", id: id) }
      do {
        result = ["content": [try await call(name, args)]]
      } catch {
        result = [
          "isError": true, "content": [["type": "text", "text": String(describing: error)]],
        ]
      }
    default: return try fault(-32601, "Method not found", id: id)
    }
    return try response(id, "result", result)
  }

  private static func recognizes(_ input: Any, as encoded: Any) -> Bool {
    if let fields = input as? Object {
      guard let known = encoded as? Object else { return false }
      return fields.allSatisfy { name, value in
        guard let target = known[name] else { return value is NSNull }
        return recognizes(value, as: target)
      }
    }
    if let array = input as? [Any] {
      guard let known = encoded as? [Any], array.count == known.count else { return false }
      return zip(array, known).allSatisfy { recognizes($0, as: $1) }
    }
    return true
  }

  // A chunk ends on a UTF-8 scalar boundary, including for one very long
  // line. Never assemble chunks from two different editor revisions.
  private static let pageBytes = 8192

  private func sourcePage(_ view: EditorConnection.Snapshot, cursor: String?) throws -> Object {
    let bytes = view.source.utf8
    var start = 0
    if let cursor {
      let parts = cursor.split(separator: ":", omittingEmptySubsequences: false)
      guard parts.count == 2, parts[0] == view.revision, let offset = Int(parts[1]),
            offset > 0, offset < bytes.count else { throw ToolError("Draft changed or invalid cursor. Inspect again.") }
      start = offset
    }
    let lower = bytes.index(bytes.startIndex, offsetBy: start)
    guard lower == bytes.endIndex || bytes[lower] & 0xc0 != 0x80 else { throw ToolError("Invalid cursor.") }
    var end = min(start + Self.pageBytes, bytes.count)
    var upper = bytes.index(bytes.startIndex, offsetBy: end)
    while upper < bytes.endIndex && bytes[upper] & 0xc0 == 0x80 {
      end -= 1
      upper = bytes.index(before: upper)
    }
    var result: Object = ["file": view.file, "revision": view.revision,
                          "source": String(decoding: bytes[lower..<upper], as: UTF8.self)]
    if bytes.count > Self.pageBytes { result["requiresMatch"] = true }
    if upper < bytes.endIndex { result["nextCursor"] = view.revision + ":" + String(end) }
    return result
  }

  // Scope every continuation to the attachment, even when the user
  // returns to an unchanged draft with the same underlying revision.
  private func editorCall(
    _ name: String, _ args: Object, editor: EditorConnection, screen: EditorScreen?,
    prefix: String, reset: Bool, attachment: DesktopEditorEndpoint.Attachment? = nil
  ) async throws -> Object {
    func local(_ key: String) throws -> String? {
      guard let value = args[key] as? String else { return nil }
      guard value.hasPrefix(prefix) else { throw EditorConnection.Failure.stale }
      return String(value.dropFirst(prefix.count))
    }
    func fields(_ preview: EditorScreen.Preview) throws -> Object {
      guard var value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preview)) as? Object
      else { throw ToolError("Invalid preview.") }
      value["revision"] = prefix + preview.revision
      value["preview"] = prefix + preview.preview
      return value
    }
    if name == "inspect" {
      if let attachment, args["view"] as? String == "tools" {
        let draft = try await editor.inspect()
        let actions = try ActiveMedia(draft, registered: await attachment.tools?() ?? [])
        return ["file": draft.file, "revision": prefix + draft.revision, "tools": try actions.fields()]
      }
      if attachment != nil, args["view"] as? String == "editors" {
        let draft = try await editor.inspect()
        return ["file": draft.file, "revision": prefix + draft.revision, "editors": try ActiveEditors(draft).editors]
      }
      let cursor = try local("cursor")
      let draft: EditorConnection.Snapshot
      let active: EditorScreen.Preview?
      var live: DesktopEditorEndpoint.LiveStatus?
      if let screen {
        (draft, active) = try await screen.inspect(editor)
      } else if let attachment, cursor == nil {
        (draft, live) = try await attachment.inspect()
        active = nil
      } else {
        draft = try await editor.inspect()
        active = nil
      }
      var info = try sourcePage(draft, cursor: cursor)
      info["revision"] = prefix + draft.revision
      if let next = info["nextCursor"] as? String { info["nextCursor"] = prefix + next }
      if let active, cursor == nil { info["active"] = try fields(active) }
      if let live {
        var status: Object = ["name": live.name, "samples": live.samples]
        if let revision = live.installed { status["installedRevision"] = prefix + revision }
        status["diagnostic"] = live.diagnostic
        status["compileMS"] = live.compileMS
        status["prepareMS"] = live.prepareMS
        status["calls"] = live.calls
        status["lastValue"] = live.lastValue
        info["liveFunction"] = status
      }
      return info
    }
    if name == "run" || name == "tap" {
      guard let screen else { throw ToolError("Preview is unavailable for the active document.") }
      if name == "run", let base = try local("revision") {
        return try fields(await screen.run(editor, revision: base, reset: reset))
      }
      if name == "tap", let preview = try local("preview"), let id = args["id"] as? String {
        return try fields(await screen.tap(editor, preview: preview, id: id))
      }
    }
    guard name == "replace_source", let base = try local("revision") else { throw ToolError("Unknown editor operation.") }
    let draft = try await editor.inspect()
    guard draft.revision == base else { throw EditorConnection.Failure.stale }
    if let attachment, let action = args["action"] as? String {
      let actions = try ActiveMedia(draft, registered: await attachment.tools?() ?? [])
      let source = try actions.edit(action, tool: args["tool"] as? String, at: args["index"] as? String,
                                    settings: args["settings"] as? [String: String] ?? [:])
      try Task.checkCancellation()
      let view = try await actions.commit(source, revision: base, to: attachment)
      return ["file": view.file, "revision": prefix + view.revision]
    }
    if attachment != nil, let site = args["site"] as? String, let field = args["field"] as? String {
      let operation: ActiveEditors.Operation
      if let value = args["value"] as? String { operation = .set(value) }
      else { operation = args["pin"] != nil ? .pin : .clear }
      let source = try ActiveEditors(draft).replacing(site: site, field: field, operation: operation)
      let view: EditorConnection.Snapshot
      if let source {
        view = try await editor.replace(source, revision: base)
      } else {
        view = try await editor.inspect()
        guard view.revision == base else { throw EditorConnection.Failure.stale }
      }
      return ["file": view.file, "revision": prefix + view.revision, "changed": source != nil]
    }
    guard let source = args["source"] as? String else { throw ToolError("Missing source.") }
    // A full replacement of a partial inspect result could discard the
    // unseen suffix. Match bytes exactly, including normalization and CRLF.
    let replacement: String
    if let match = args["match"] as? String {
      let needle = Data(match.utf8)
      var bytes = Data(draft.source.utf8)
      guard !needle.isEmpty, let range = bytes.range(of: needle),
            bytes.range(of: needle, in: (range.lowerBound + 1)..<bytes.endIndex) == nil
      else { throw ToolError("Match must occur exactly once. Include more context.") }
      bytes.replaceSubrange(range, with: source.utf8)
      replacement = String(decoding: bytes, as: UTF8.self)
    } else {
      guard draft.source.utf8.count <= Self.pageBytes else {
        throw ToolError("Large file. Supply a unique match and its replacement source.")
      }
      replacement = source
    }
    let view = try await editor.replace(replacement, revision: base)
    return ["file": view.file, "revision": prefix + view.revision]
  }

  private func call(_ name: String, _ args: Object) async throws -> Object {
    func text(_ object: Object) throws -> Object {
      let data = try JSONSerialization.data(withJSONObject: object)
      guard data.count <= 4 * Self.maxRequest else { throw ToolError("Result exceeds 4 MiB.") }
      return ["type": "text", "text": String(decoding: data, as: UTF8.self)]
    }
    func resetOption() throws -> Bool {
      struct Options: Decodable { var reset: Bool? }
      guard !(args["reset"] is NSNull),
        let options = try? JSONDecoder().decode(
          Options.self, from: JSONSerialization.data(withJSONObject: args))
      else { throw ToolError("Expected a boolean reset option.") }
      return options.reset ?? false
    }
    if let asset {
      if name == "inspect" {
        let entries = try await asset.inspect()
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entries))
        return try text(["file": asset.file, "tools": fields])
      }
      if name == "read_result", let cursor = args["cursor"] as? String, let result = assetResult {
        return try text(result.page(cursor))
      }
      guard name == "process_tool", let id = args["id"] as? String, let format = args["format"] as? String,
            args["settings"] == nil || args["settings"] is [String: String] else {
        throw ToolError("Select a tool and supply named settings as strings.")
      }
      guard !processingAsset else { throw ToolError("A tool is already processing this asset.") }
      processingAsset = true
      defer { processingAsset = false }
      let product = try await asset.process(id: id, settings: args["settings"] as? [String: String] ?? [:], format: format)
      try Task.checkCancellation()
      let result = ToolResultPages(format: format, product: product)
      assetResult = result
      return try text(result.page(nil))
    }
    if let desktop {
      let attachment = try await desktop.capture()
      let result: Object
      do {
        result = try text(await editorCall(
          name, args, editor: attachment.editor, screen: attachment.screen,
          prefix: attachment.id.uuidString + ".", reset: name == "run" && resetOption(),
          attachment: attachment))
      } catch {
        // Retired workers must not leak a late diagnostic to another editor.
        try await desktop.check(attachment.id)
        throw error
      }
      try await desktop.check(attachment.id)
      return result
    }
    if let editor {
      return try text(await editorCall(name, args, editor: editor, screen: editorScreen,
                                       prefix: "", reset: name == "run" && resetOption()))
    }
    guard var project, let executable, let worker else { throw ToolError("Missing project.") }
    if try project.refresh() {
      self.project = project
      revision = UUID().uuidString
    }
    if name == "inspect" {
      var info: Object = ["file": project.file.lastPathComponent, "revision": revision]
      if project.isSwift {
        info["source"] = String(decoding: project.original, as: UTF8.self)
      } else {
        let scene = try Document.read(project.original).scene
        let inspection = try Inspection(scene, path: args["path"] as? String)
        info["scene"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(inspection))
      }
      return try text(info)
    }
    func screenResult(_ frame: ScreenFrame) throws -> Object {
      let token = UUID().uuidString
      let preview = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frame))
      let response = try text([
        "revision": activeRevision ?? "", "preview": token, "screen": preview,
      ])
      screenPreview = token
      return response
    }
    if let player, name == "tap" {
      guard let token = screenPreview, args["preview"] as? String == token,
        let id = args["id"] as? String
      else { throw ToolError("Stale SwiftUI preview.") }
      return try screenResult(player.runScreen(tap: id))
    }
    if let player, name == "run" || name == "step" {
      let frame: GameFrame
      if name == "run" {
        guard args["revision"] as? String == revision else { throw ProjectError.conflict }
        if ScreenFrame.recognizes(project.original) {
          let result = try player.runScreen(source: project.original, reset: resetOption())
          activeRevision = revision
          return try screenResult(result)
        }
        guard args["reset"] == nil else { throw ToolError("Use reset only with SwiftUI screens.") }
        frame = try player.run(source: project.original)
        screenPreview = nil
        activeRevision = revision
      } else {
        struct Input: Decodable {
          var frames: Int?
          var x: Float?
          var start: Bool?
        }
        guard !args.values.contains(where: { $0 is NSNull }),
          let input = try? JSONDecoder().decode(
            Input.self, from: JSONSerialization.data(withJSONObject: args))
        else { throw ToolError("Expected an integer frame count, numeric x and boolean start.") }
        frame = try player.run(frames: input.frames ?? 1, x: input.x, start: input.start ?? false)
      }
      return try text([
        "revision": activeRevision ?? "", "state": frame.state, "marks": frame.marks.count,
        "wasmBytes": frame.wasmBytes, "compileMS": frame.compileMS,
        "reusedFunctions": frame.reusedFunctions,
      ])
    }
    if let linkPlayer, name == "source_link" {
      guard args["revision"] as? String == revision else { throw ProjectError.conflict }
      guard revision == activeRevision else {
        throw ToolError("Inspect and run the current source before drafting a link.")
      }
      let draft = try linkPlayer.draft(project, executable: executable)
      return try text([
        "revision": revision, "url": draft.url, "sourceBytes": draft.sourceBytes,
        "compressedBytes": draft.compressedBytes, "assets": draft.assets, "notice": draft.notice,
      ])
    }
    if let player, name == "render" {
      guard let frame = player.frame else {
        throw ToolError("Run a game first. SwiftUI returns a screen description.")
      }
      return [
        "type": "image", "mimeType": "image/png", "data": try frame.png().base64EncodedString(),
      ]
    }
    if name == "render" {
      let png = try worker.run(project.original, focus: args["focus"] as? String, export: false)
      return ["type": "image", "mimeType": "image/png", "data": png.base64EncodedString()]
    }
    if name == "export_glb" {
      let glb = try worker.run(project.original, focus: nil, export: true)
      return [
        "type": "resource",
        "resource": [
          "uri": "shaker://project/scene.glb",
          "mimeType": "model/gltf-binary", "blob": glb.base64EncodedString(),
        ],
      ]
    }
    guard args["revision"] as? String == revision else { throw ProjectError.conflict }
    var candidate = project
    if let source = args["source"] as? String {
      candidate.draft = Data(source.utf8)
    } else {
      guard let edits = args["edits"] as? [Object], (1...64).contains(edits.count) else {
        throw ToolError("Provide 1 to 64 edits.")
      }
      let batch = try JSONDecoder().decode(
        [Edit].self, from: JSONSerialization.data(withJSONObject: edits))
      // Codable normally drops unknown keys, including a URL in place of
      // the optional inline environment map. Reject ignored fields at any depth.
      let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(batch))
      guard Self.recognizes(edits, as: encoded) else {
        throw ToolError("Unknown scene edit field.")
      }
      // Only scene operations. In particular, .source accepts a document-relative
      // file name, and .rebuild and .reconcile also change embedded Swift.
      for edit in batch {
        switch edit {
        case .source, .rebuild, .reconcile:
          throw ToolError("Scene edits cannot change source files.")
        case .set, .appearance, .finish, .transform, .rename, .hide, .add, .replace, .remove,
          .camera, .environment, .animate, .key, .keyCamera:
          break
        }
      }
      var editor = try Editor(Document.read(candidate.original))
      try editor.apply(batch)
      candidate.draft = try editor.document.encoded()
    }
    try candidate.save()
    self.project = candidate
    revision = UUID().uuidString
    return try text(["revision": revision, "file": candidate.file.lastPathComponent])
  }
}
