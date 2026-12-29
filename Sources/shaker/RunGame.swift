import ArgumentParser
import Foundation
import ShakerMCP
import ShakerWorkspace

struct RunGame: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run", abstract: "Compile a Swift game using FTLS and simulate it locally.",
    shouldDisplay: GameWorker.available)
  @Argument(help: "Swift game file or directory.") var path: String = "."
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
    guard file.isSwift else { throw ValidationError("Choose a Swift game.") }
    let player = GamePlayer(executable: executable)
    let frame = try player.run(source: file.original, frames: frames, x: x, start: start)
    if let output {
      try frame.png().write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
    }
    try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(frame) + Data([10]))
  }
}
