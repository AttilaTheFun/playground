import Foundation

/// A trusted address is supplied by the editor or process launcher. Neither
/// project metadata nor a request from an agent chooses the recipient site.
public struct SourcePlayer: Sendable {
  public let address: String
  public static let publishedAddress = "https://attilathefun.github.io/shaker/play/"

  /// Only native apps default to the published player. A malformed explicit
  /// override disables sharing instead of routing the link somewhere else.
  public static func native(override: String?) -> Self? {
    Self(override ?? publishedAddress)
  }

  public init?(_ address: String) {
    guard address.utf8.count <= 2048,
      address.range(
        of: #"\Ahttps?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~-]*)*\z"#,
        options: .regularExpression) != nil,
      let parts = URLComponents(string: address), let host = parts.host,
      !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
      (1...65535).contains(parts.port ?? 443),
      parts.scheme == "https" || host == "127.0.0.1" || host == "localhost",
      !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    else { return nil }
    self.address = address
  }
}

/// Capture the reviewed bytes. Swift String equality accepts canonically
/// equivalent text, but a change of UTF-8 bytes requires another review.
public struct SourceReview: Sendable {
  public enum Failure: Error { case changed, invalidDestination }

  public let bytes: Data
  public let player: SourcePlayer
  public let requiresEscaping: Bool
  public let display: String

  public init(bytes: Data, player: SourcePlayer) throws {
    guard (1...65536).contains(bytes.count), !bytes.contains(0),
      let text = String(data: bytes, encoding: .utf8), text.utf8.elementsEqual(bytes)
    else { throw SourceArchive.Failure.invalidSource }
    self.bytes = bytes
    self.player = player
    requiresEscaping = text.unicodeScalars.contains { scalar in
      switch scalar.properties.generalCategory {
      case .control: scalar != "\n" && scalar != "\t"
      case .format, .lineSeparator, .paragraphSeparator: true
      default: false
      }
    }
    display = requiresEscaping ? Self.quoted(text) : text
  }

  /// Make a link locally, with only the reviewed Swift in its fragment.
  public func link(ifCurrent latest: Data?) throws -> URL {
    guard bytes == latest else { throw Failure.changed }
    let archive = try SourceArchive(bytes)
    guard let url = URL(string: player.address + archive.fragment) else { throw Failure.invalidDestination }
    return url
  }

  private static func quoted(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\n": result += "\"\n\""
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      default:
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator:
          result += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
        default: result.unicodeScalars.append(scalar)
        }
      }
    }
    return result + "\""
  }
}
