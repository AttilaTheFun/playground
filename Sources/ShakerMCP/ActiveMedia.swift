import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerTools
import ShakerWorkspace

/// A desktop agent gets a transformation of the active draft. Referenced
/// project assets stay outside this grant, even for Freeze and Flatten.
struct ActiveMedia: Sendable {
  private let document: MediaDocument
  private let registration: ToolRegistration
  private let frozen: Bool
  private let count: Int

  init(_ draft: EditorConnection.Snapshot, registered: Set<String>) throws {
    guard !registered.isEmpty else { throw ToolError("No media tools enabled for this project.") }
    document = try MediaDocument(swiftSource: draft.source)
    switch document {
    case .image(let image):
      registration = .liveTrace
      frozen = image.isFrozen
      count = image.effects.count
    case .audio(let audio):
      registration = .reconstructSound
      frozen = audio.isFrozen
      count = audio.effects.count
    default: throw ToolError("Select a Swift image or audio recipe.")
    }
    guard registered.contains(registration.id) else { throw ToolError("This tool is disabled in Editor.swift.") }
  }

  func fields() throws -> [[String: Any]] {
    let settings = try JSONEncoder().encode(ToolActions.fields(for: registration))
    let external = !document.resourcePaths.isEmpty
    let actions = frozen ? (external ? ["unfreeze"] : ["unfreeze", "flatten"])
                         : (external ? ["live"] : ["live", "freeze", "flatten"])
    return [["id": registration.id, "settings": try JSONSerialization.jsonObject(with: settings),
             "input": registration.input, "output": registration.output, "frozen": frozen,
             "effects": count, "actions": actions, "referencesAssets": external]]
  }

  func edit(_ action: String, tool: String?, at index: String?, settings: [String: String]) throws -> String {
    guard let mode = ToolActions.Mode(rawValue: action), tool == nil || tool == registration.id,
          mode != .live || tool != nil, mode != .unfreeze || frozen,
          mode == .unfreeze || mode == .live || document.resourcePaths.isEmpty else {
      throw ToolError("Choose an available action. Open referenced assets in the editor to freeze or flatten them.")
    }
    let position = index.flatMap(Int.init)
    if let index, position.map({ String($0) }) != index { throw ToolError("Use a zero-based effect index.") }
    return try ToolActions.editing(document, mode: mode, tool: tool == nil ? nil : registration,
                                   settings: settings, index: position).swiftSource()
  }

  @MainActor func commit(_ source: String, revision: String,
                         to attachment: DesktopEditorEndpoint.Attachment) throws -> EditorConnection.Snapshot {
    guard attachment.tools?().contains(registration.id) == true else { throw EditorConnection.Failure.stale }
    return try attachment.editor.replace(source, revision: revision)
  }
}
