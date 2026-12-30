import Foundation

/// The process keeps the FTLS session warm. Source and state remain in
/// the host too, so a failed candidate never replaces the last playable game.
public final class GamePlayer {
  private let executable: URL
  private var child: PreviewProcess?
  private var input: FileHandle?
  private var output: FileHandle?
  private var active: String?
  public private(set) var frame: GameFrame?
  public private(set) var screen: ScreenFrame?

  public init(executable: URL) { self.executable = executable }

  deinit { stop() }

  private func stop() {
    try? input?.close()
    try? output?.close()
    child?.stop()
    child = nil
    input = nil
    output = nil
  }

  private func exchange(_ request: GameRequest) throws -> GameReply {
    if child?.isRunning != true {
      stop()
      let stdin = Pipe()
      let stdout = Pipe()
      let process = try PreviewProcess(executable, ["game-worker"], input: stdin, output: stdout)
      input = stdin.fileHandleForWriting
      output = stdout.fileHandleForReading
      child = process
    }
    guard let child, let input, let output else { throw ToolError("Could not start FTLS.") }
    let expires = DispatchTime.now() + 5
    let deadline = DispatchWorkItem { child.stop() }
    DispatchQueue.global().asyncAfter(deadline: expires, execute: deadline)
    defer { deadline.cancel() }
    do {
      try input.write(contentsOf: JSONEncoder().encode(request) + Data([10]))
      var line = Data()
      repeat {
        let chunk = output.availableData
        guard !chunk.isEmpty, line.count + chunk.count <= 262144
        else {
          throw ToolError("Invalid worker response.")
        }
        line.append(chunk)
      } while line.last != 10
      let reply = try JSONDecoder().decode(GameReply.self, from: line)
      guard DispatchTime.now() < expires else { throw ToolError("FTLS timed out.") }
      return reply
    } catch {
      stop()
      throw ToolError(
        "FTLS stopped or exceeded its five-second limit. The previous preview is unchanged.")
    }
  }

  /// With no new source, continue the installed game even if the file has errors.
  @discardableResult
  public func run(source: Data? = nil, frames: Int = 0, x: Float? = nil, start: Bool = false) throws
    -> GameFrame
  {
    guard (0...120).contains(frames), (0...360).contains(x ?? 0) else {
      throw ToolError("Use 0–120 frames and an optional pointer x in 0–360.")
    }
    let swift: String
    if let source {
      guard source.count <= 65536, let text = String(data: source, encoding: .utf8) else {
        throw ToolError("Use a UTF-8 game source of at most 64 KiB.")
      }
      swift = text
    } else if let active, frame != nil {
      swift = active
    } else {
      throw ToolError("Run the project first.")
    }
    let request = GameRequest(
      source: swift, state: frame?.state ?? Array(repeating: 0, count: 8),
      frames: frames, x: x, start: start)
    switch try exchange(request) {
    case .failure(let message): throw ToolError(message)
    case .screen: throw ToolError("Unexpected SwiftUI result.")
    case .frame(let result):
      try result.validate()
      active = swift
      screen = nil
      frame = result
      return result
    }
  }

  @discardableResult
  public func runScreen(source: Data? = nil, tap: String? = nil, reset: Bool = false) throws
    -> ScreenFrame
  {
    let text: String
    if let source {
      guard source.count <= 65536, let swift = String(data: source, encoding: .utf8),
        tap == nil
      else { throw ToolError("Use UTF-8 Swift up to 64 KiB. Tap after running.") }
      text = swift
    } else if let active, screen != nil, let tap, !reset,
      screen?.buttons.contains(where: { $0.id == tap }) == true
    {
      text = active
    } else {
      throw ToolError("Choose a visible button ID from the last SwiftUI preview.")
    }
    let result = try evaluateScreen(text, previous: reset ? nil : screen, tap: tap)
    active = text
    frame = nil
    screen = result
    return result
  }

  /// The editor validates its revision after the worker responds. Keep
  /// candidate state out of the visible preview until that check passes.
  func evaluateScreen(_ text: String, previous: ScreenFrame?, tap: String?) throws -> ScreenFrame {
    let input = ScreenInput(screen: previous?.screen, values: previous?.state ?? [:], tap: tap)
    let request = GameRequest(
      source: text, state: [], frames: 0, x: nil, start: false, screen: input)
    switch try exchange(request) {
    case .failure(let message): throw ToolError(message)
    case .frame: throw ToolError("Unexpected game result.")
    case .screen(let result):
      guard (1...128).contains(result.screen.utf8.count), result.state.count <= 32,
        result.buttons.count + result.labels.count <= 1024,
        Set(result.buttons.map(\.id)).count == result.buttons.count,
        result.compileMS.isFinite, (1...1_048_576).contains(result.wasmBytes)
      else { throw ToolError("Invalid SwiftUI result.") }
      return result
    }
  }
}
