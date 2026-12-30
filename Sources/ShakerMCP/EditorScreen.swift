import Foundation
import ShakerWorkspace

/// Each document has one warm worker. Only the accepted screen and source
/// are used to resume, even when a superseded candidate compiled successfully.
private actor ScreenWorker {
  let player: GamePlayer

  init(executable: URL) { player = GamePlayer(executable: executable) }

  func evaluate(_ text: String, previous: ScreenFrame?, tap: String?) throws -> ScreenFrame {
    try player.evaluateScreen(text, previous: previous, tap: tap)
  }
}

@MainActor public final class EditorScreen {
  public struct Preview: Encodable, Sendable {
    public let revision: String
    public let preview: String
    public let screen: ScreenFrame
  }

  public private(set) var current: Preview?
  private var installed = ""
  public private(set) var busy = false
  private let worker: ScreenWorker
  private let changed: @MainActor (Preview) -> Void

  public init(executable: URL, changed: @escaping @MainActor (Preview) -> Void) {
    worker = ScreenWorker(executable: executable)
    self.changed = changed
  }

  public func inspect(_ editor: EditorConnection) throws -> (EditorConnection.Snapshot, Preview?) {
    (try editor.inspect(), current)
  }

  public func run(
    _ editor: EditorConnection, revision: String, reset: Bool = false
  ) async throws -> Preview {
    let draft = try editor.inspect()
    guard draft.revision == revision else { throw EditorConnection.Failure.stale }
    guard draft.source.utf8.count <= 65536, ScreenFrame.recognizes(Data(draft.source.utf8)) else {
      throw ToolError("Preview needs one SwiftUI screen of at most 64 KiB.")
    }
    return try await update(editor, source: draft.source, revision: revision, reset: reset)
  }

  public func tap(_ editor: EditorConnection, preview: String, id: String) async throws -> Preview {
    _ = try editor.inspect()
    guard let current, current.preview == preview,
      current.screen.buttons.contains(where: { $0.id == id })
    else { throw ToolError("Stale SwiftUI preview.") }
    return try await update(editor, source: installed, revision: current.revision, tap: id)
  }

  private func update(
    _ editor: EditorConnection, source: String, revision: String, reset: Bool = false,
    tap: String? = nil
  ) async throws -> Preview {
    guard !busy else { throw ToolError("Preview is busy. Inspect again after the update.") }
    busy = true
    defer { busy = false }
    let frame = try await worker.evaluate(source, previous: reset ? nil : current?.screen, tap: tap)
    try Task.checkCancellation()
    let latest = try editor.inspect()
    // Taps address the installed program while a draft can still be broken.
    guard tap != nil || latest.revision == revision else { throw EditorConnection.Failure.stale }
    let preview = Preview(revision: revision, preview: UUID().uuidString, screen: frame)
    installed = source
    current = preview
    changed(preview)
    return preview
  }
}
