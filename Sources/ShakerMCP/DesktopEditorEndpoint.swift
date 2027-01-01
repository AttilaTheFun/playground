import Foundation
import ShakerWorkspace

/// One opt-in desktop listener, with authority only over the editor that
/// the foreground UI attached. Closing a document leaves the listener idle.
/// Turning access off retires the endpoint and every outstanding attachment.
@MainActor public final class DesktopEditorEndpoint {
  /// Read-only telemetry for a function already started by the person
  /// editing this file. The agent cannot start or invoke it.
  public struct LiveStatus: Sendable {
    public let name: String
    public let installed: String?
    public let samples: [Float]
    public let diagnostic: String?
    public let compileMS: Double?
    public let prepareMS: Double?
    public let calls: Int?
    public let lastValue: Float?

    public init(name: String, installed: String?, samples: [Float], diagnostic: String?,
                compileMS: Double? = nil, prepareMS: Double? = nil,
                calls: Int? = nil, lastValue: Float? = nil) {
      self.name = name
      self.installed = installed
      self.samples = samples
      self.diagnostic = diagnostic
      self.compileMS = compileMS
      self.prepareMS = prepareMS
      self.calls = calls
      self.lastValue = lastValue
    }
  }

  public typealias LiveReader = @MainActor @Sendable (String) -> LiveStatus?
  public typealias ToolReader = @MainActor @Sendable () -> Set<String>

  struct Attachment: Sendable {
    let id = UUID()
    let editor: EditorConnection
    let screen: EditorScreen?
    let live: LiveReader?
    let tools: ToolReader?

    /// Sample the draft and display in the same main actor turn.
    @MainActor func inspect() throws -> (EditorConnection.Snapshot, LiveStatus?) {
      let draft = try editor.inspect()
      return (draft, live?(draft.revision))
    }
  }

  nonisolated let preview: Bool
  private var current: Attachment?
  private var disconnected = false

  public init(preview: Bool) {
    self.preview = preview
  }

  /// Give each document its own agent connection. The user can keep an
  /// independent connection to the same preview after the agent leaves.
  @discardableResult
  public func attach(_ editor: EditorConnection, screen: EditorScreen? = nil, live: LiveReader? = nil,
                     tools: ToolReader? = nil) -> UUID? {
    guard !disconnected else { return nil }
    if let current, current.editor === editor { return current.id }
    current?.editor.disconnect()
    let next = Attachment(editor: editor, screen: preview ? screen : nil,
                          live: preview && screen == nil ? live : nil, tools: tools)
    current = next
    return next.id
  }

  /// An outgoing view can disappear after the incoming editor attached.
  /// Only the view that owns the current attachment can remove it.
  public func detach(_ id: UUID) {
    guard current?.id == id else { return }
    current?.editor.disconnect()
    current = nil
  }

  public func disconnect() {
    disconnected = true
    if let current { detach(current.id) }
  }

  func capture() throws -> Attachment {
    guard !disconnected else { throw EditorConnection.Failure.disconnected }
    guard let current else { throw ToolError("No active document. Open a Swift file in Shaker.") }
    return current
  }

  func check(_ id: UUID) throws {
    guard !disconnected else { throw EditorConnection.Failure.disconnected }
    guard current?.id == id else { throw ToolError("The active document changed. Inspect it again.") }
  }
}
