import Foundation

/// Host-owned state for the same 360 × 600 numeric player as the web app.
/// Every request is self-contained so a new process can resume after a trap.
public struct GameRequest: Codable, Sendable {
  public var source: String
  public var state: [Float]
  public var frames: Int
  public var x: Float?
  public var start: Bool
  public var screen: ScreenInput? = nil
}

public struct GameFrame: Codable, Sendable {
  public let state: [Float]
  public let marks: [[Float]]
  public let compileMS: Double
  public let reusedFunctions: Int
  public let wasmBytes: Int

  public init(
    state: [Float], marks: [[Float]], compileMS: Double, reusedFunctions: Int, wasmBytes: Int
  ) throws {
    self.state = state
    self.marks = marks
    self.compileMS = compileMS
    self.reusedFunctions = reusedFunctions
    self.wasmBytes = wasmBytes
    try validate()
  }

  /// Standalone FTLS modules only contain types, functions, the fuel
  /// global, exports and code. The engine performs full Wasm validation.
  public static func checkModule(_ wasm: [UInt8]) throws {
    guard (8...524288).contains(wasm.count) else { throw ToolError("Invalid module size.") }
    var cursor = 8
    while cursor < wasm.count {
      guard [1, 3, 6, 7, 10].contains(wasm[cursor]) else {
        throw ToolError("Unsupported module section.")
      }
      cursor += 1
      var length = 0
      var shift = 0
      while true {
        guard cursor < wasm.count, shift <= 28 else { throw ToolError("Invalid section length.") }
        let b = wasm[cursor]
        cursor += 1
        length |= Int(b & 127) << shift
        if b < 128 { break }
        shift += 7
      }
      guard length <= wasm.count - cursor else { throw ToolError("Incomplete section.") }
      cursor += length
    }
  }

  public static func checkState(_ state: [Float]) throws {
    guard state.count == 8, state.allSatisfy({ abs($0) <= 10_000_000 }),
      [0, 1, 2].contains(state[0]), state[1] >= 0, state[1].rounded() == state[1]
    else { throw ToolError("Invalid game state.") }
  }

  func validate() throws {
    try Self.checkState(state)
    guard marks.count <= 512 else { throw ToolError("Too many drawing commands.") }
    for mark in marks {
      guard mark.count == 8, [1, 2, 3].contains(mark[0]),
        (0...16_777_215).contains(mark[1]), mark[1].rounded() == mark[1],
        mark.dropFirst(2).allSatisfy({ abs($0) <= 8192 }),
        mark[0] != 2 || (mark[4] >= 0 && mark[5] >= 0)
      else { throw ToolError("Invalid drawing command.") }
    }
  }
}

public enum GameReply: Codable, Sendable {
  case frame(GameFrame)
  case screen(ScreenFrame)
  case failure(String)
}
