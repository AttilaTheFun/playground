import Foundation

/// The process keeps the FTLS session warm. Source and state remain in
/// the host too, so a failed candidate never replaces the last playable game.
public final class GamePlayer {
  private let executable: URL
  private var child: Process?
  private var input: FileHandle?
  private var output: FileHandle?
  private var active: String?
  public private(set) var frame: GameFrame?

  public init(executable: URL) { self.executable = executable }

  deinit { stop() }

  private func stop() {
    try? input?.close()
    try? output?.close()
    if let child, child.isRunning {
      child.terminate()
      child.waitUntilExit()
    }
    child = nil
    input = nil
    output = nil
  }

  private func exchange(_ request: GameRequest) throws -> GameReply {
    if child?.isRunning != true {
      stop()
      let process = Process()
      process.executableURL = executable
      process.environment = [:]
      process.arguments = ["game-worker"]
      let stdin = Pipe()
      let stdout = Pipe()
      process.standardInput = stdin
      process.standardOutput = stdout
      process.standardError = FileHandle.nullDevice
      try process.run()
      input = stdin.fileHandleForWriting
      output = stdout.fileHandleForReading
      child = process
    }
    guard let child, let input, let output else { throw ToolError("Could not start FTLS.") }
    let deadline = DispatchWorkItem {
      if child.isRunning { child.terminate() }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: deadline)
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
      return try JSONDecoder().decode(GameReply.self, from: line)
    } catch {
      stop()
      throw ToolError(
        "FTLS stopped or exceeded its five-second limit. The previous game is unchanged.")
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
    } else if let active {
      swift = active
    } else {
      throw ToolError("Run the project first.")
    }
    let request = GameRequest(
      source: swift, state: frame?.state ?? Array(repeating: 0, count: 8),
      frames: frames, x: x, start: start)
    switch try exchange(request) {
    case .failure(let message): throw ToolError(message)
    case .frame(let result):
      try result.validate()
      active = swift
      frame = result
      return result
    }
  }
}
