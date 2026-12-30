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

  // Match the browser's choice of entry point, even for mixed files.
  static func checkGameSource(_ data: Data) throws {
    if String(decoding: data, as: UTF8.self).range(
      of: #"(?m)^\s*import[ \t]+SwiftUI\b"#, options: .regularExpression) != nil
    {
      throw ToolError("SwiftUI source links are not yet supported by this CLI. Select a Swift game.")
    }
  }

  /// Check a fresh launch with no edits, user input or game
  /// state. A warm session may succeed where a recipient's first run traps.
  public func draft(_ project: ProjectFile, executable: URL) throws -> Draft {
    guard project.isSwift else { throw ToolError("Select a Swift file.") }
    let source = project.original
    try Self.checkGameSource(source)
    try GamePlayer(executable: executable).run(source: source)
    let archive = try SourceArchive(source)
    return Draft(
      url: base + archive.fragment, sourceBytes: source.count,
      compressedBytes: archive.compressedBytes)
  }
}
