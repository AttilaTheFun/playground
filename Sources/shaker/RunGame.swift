import ArgumentParser
import Foundation
import ShakerMCP
import ShakerWorkspace

struct RunGame: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run", abstract: "Run a Swift game or inspect a SwiftUI screen locally with FTLS.",
    shouldDisplay: GameWorker.available)
  @Argument(help: "Swift file or directory.") var path: String = "."
  @Option(help: "Tap a visible SwiftUI button by ID or unique label. Repeat to tap again.")
  var tap: [String] = []
  @Flag(help: "Send a start press.") var start = false
  @Option(help: "Number of 60 Hz steps (0–120).") var frames = 0
  @Option(help: "Hold the pointer at this horizontal position (0–360).") var x: Float?
  @Option(name: .shortAndLong, help: "Also write the final PNG to a new file.") var output: String?

  func run() throws {
    guard GameWorker.available, let executable = Bundle.main.executableURL else {
      throw ValidationError("Build the Shaker CLI with Bazel to enable FTLS.")
    }
    #if os(Linux) || os(macOS)
      signal(SIGPIPE, SIG_IGN)
      // An inherited SIG_IGN would let the kernel reap our workers early.
      signal(SIGCHLD, SIG_DFL)
    #endif
    let file = try ProjectFile(opening: URL(fileURLWithPath: path))
    guard file.isPlayerSource else { throw ValidationError("Choose a Swift game or screen source file.") }
    let player = GamePlayer(executable: executable)
    if ScreenFrame.recognizes(file.original) {
      guard !start, frames == 0, x == nil, output == nil, tap.count <= 128 else {
        throw ValidationError("For SwiftUI use up to 128 --tap options. PNG output is for games.")
      }
      var preview = try player.runScreen(source: file.original)
      for choice in tap {
        let matching = preview.buttons.filter { $0.id == choice || $0.label == choice }
        guard matching.count == 1, let button = matching.first else {
          throw ValidationError("Choose a visible button ID or a unique label.")
        }
        preview = try player.runScreen(tap: button.id)
      }
      try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(preview) + Data([10]))
      return
    }
    guard tap.isEmpty else { throw ValidationError("Use --tap with a SwiftUI screen.") }
    let frame = try player.run(source: file.original, frames: frames, x: x, start: start)
    if let output {
      try frame.png().write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
    }
    try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(frame) + Data([10]))
  }
}
