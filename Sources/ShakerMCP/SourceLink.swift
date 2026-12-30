import Foundation
import ShakerSourceLinks
import ShakerWorkspace

/// Only the person starting the process chooses where the Swift will run.
/// A project, guest, or MCP call cannot redirect the link to another site.
public struct LinkPlayer: Sendable {
  let base: String

  public init(_ address: String) throws {
    guard address.utf8.count <= 2048,
      address.range(
        of: #"\Ahttps?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~-]*)*\z"#,
        options: .regularExpression) != nil,
      let parts = URLComponents(string: address), let host = parts.host,
      !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
      (1...65535).contains(parts.port ?? 443),
      parts.scheme == "https" || host == "127.0.0.1" || host == "localhost",
      !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    else {
      throw ToolError(
        "Use a trusted HTTPS player URL or local loopback HTTP URL with a simple path and no credentials, query or fragment."
      )
    }
    base = address
  }

  public struct Draft: Encodable, Sendable {
    public let url: String
    public let sourceBytes: Int
    public let compressedBytes: Int
    public let assets: [String] = []
    public let notice =
      "Anyone with this link can read and remix the complete Swift file. Review it before sharing. No upload was made."
  }

  /// Check a fresh launch with no edits, user input, sample rows or game
  /// state. A warm session may succeed where a recipient's first run traps.
  public func draft(_ project: ProjectFile, executable: URL) throws -> Draft {
    guard project.isPlayerSource else { throw ToolError("Select a Swift game or screen source file.") }
    let source = project.original
    let check = GamePlayer(executable: executable)
    if ScreenFrame.recognizes(source) {
      try check.runScreen(source: source)
    } else {
      try check.run(source: source)
    }
    let archive = try SourceArchive(source)
    return Draft(
      url: base + archive.fragment, sourceBytes: source.count,
      compressedBytes: archive.compressedBytes)
  }
}
