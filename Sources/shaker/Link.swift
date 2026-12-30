import ArgumentParser
import Foundation
import ShakerMCP
import ShakerWorkspace

struct Link: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "link",
    abstract: "Check a Swift project and print a source link without uploading.",
    shouldDisplay: GameWorker.available)
  @Argument(help: "Swift file or directory.") var path: String = "."
  @Option(
    name: .customLong("player-url"),
    help: "Trusted Shaker player URL. The player can read the source.")
  var playerURL: String

  func run() throws {
    guard GameWorker.available, let executable = Bundle.main.executableURL else {
      throw ValidationError("Build the Shaker CLI with Bazel to enable FTLS.")
    }
    #if os(Linux) || os(macOS)
      signal(SIGPIPE, SIG_IGN)
      // The fresh launch check owns and reaps its preview worker.
      signal(SIGCHLD, SIG_DFL)
    #endif
    let player = try LinkPlayer(playerURL)
    let file = try ProjectFile(opening: URL(fileURLWithPath: path))
    let draft = try player.draft(file, executable: executable)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    try FileHandle.standardOutput.write(contentsOf: encoder.encode(draft) + Data([10]))
  }
}
