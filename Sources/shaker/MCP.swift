import ArgumentParser
import Foundation
import ShakerMCP

struct MCP: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "mcp", abstract: "Serve a selected project over MCP stdio.")
  @Argument(help: "Project file or directory.") var path: String = "."

  @Flag(name: .shortAndLong, help: "Serve MCP at /mcp on IPv4 loopback. Requires SHAKER_MCP_TOKEN.")
  var daemon = false
  @Option(name: .shortAndLong, help: "Loopback port (default 8420).")
  var port: UInt16?
  @Option(
    name: .customLong("player-url"), help: "Enable source_link for a trusted Shaker player URL.")
  var playerURL: String?

  mutating func run() async throws {
    guard let executable = Bundle.main.executableURL else {
      throw ValidationError("Cannot locate the Shaker executable.")
    }
    #if os(Linux) || os(macOS)
      signal(SIGPIPE, SIG_IGN)
      // An inherited SIG_IGN would let the kernel reap our workers early.
      signal(SIGCHLD, SIG_DFL)
    #endif
    let session = try AgentSession(
      url: URL(fileURLWithPath: path), executable: executable, games: GameWorker.available,
      linkPlayer: try playerURL.map(LinkPlayer.init))
    if daemon {
      #if os(Linux) || os(macOS)
        guard let token = ProcessInfo.processInfo.environment["SHAKER_MCP_TOKEN"] else {
          throw ValidationError("Set SHAKER_MCP_TOKEN to a random private value of 32–256 printable ASCII characters.")
        }
        guard port != 0 else { throw ValidationError("Specify a nonzero port.") }
        try await LoopbackMCP(port: port ?? 8420, session: session).serve(token: token) { actual in
          try? FileHandle.standardError.write(
            contentsOf: Data("Shaker MCP at http://127.0.0.1:\(actual)/mcp\n".utf8))
        }
        return
      #else
        throw ValidationError("Use stdio on this platform.")
      #endif
    }
    guard port == nil else { throw ValidationError("Use -d with -p.") }
    let input = FileHandle.standardInput
    let output = FileHandle.standardOutput
    var line = Data()
    while true {
      let chunk = input.availableData
      if chunk.isEmpty { return }
      for byte in chunk {
        if byte == 10 {
          if let reply = try await session.receive(line) {
            try output.write(contentsOf: reply + Data([10]))
          }
          line.removeAll(keepingCapacity: true)
        } else {
          guard line.count < AgentSession.maxRequest else {
            throw ValidationError("Request exceeds 1 MiB.")
          }
          line.append(byte)
        }
      }
    }
  }
}

/// Re-enter this executable with just the document snapshot on stdin.
struct MCPPreview: AsyncParsableCommand {
  static let configuration = CommandConfiguration(commandName: "mcp-preview", shouldDisplay: false)
  @Flag var export = false
  @Option var focus: String?
  func run() async throws {
    let result = try await SceneWorker.preview(
      FileHandle.standardInput.readToEnd() ?? Data(), focus: focus, export: export)
    try FileHandle.standardOutput.write(contentsOf: result)
  }
}
