import Foundation

/// A snapshot for file export, including sources too large for a player link.
public struct SwiftFileCopy: Sendable {
  public let data: Data
  public let filename: String

  public init(data: Data, projectName: String) {
    self.data = data
    let separators = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
    let clean = String(projectName.unicodeScalars.map { scalar -> Character in
      switch scalar.properties.generalCategory {
      case .format, .lineSeparator, .paragraphSeparator: return "-"
      default: return separators.contains(scalar) ? "-" : Character(scalar)
      }
    })
    let trimmed = clean.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
    let stem = trimmed.lowercased().hasSuffix(".swift") ? String(trimmed.dropLast(6)) : trimmed
    var name = ""
    for character in stem {
      guard name.utf8.count + character.utf8.count <= 200 else { break }
      name.append(character)
    }
    filename = (name.isEmpty ? "Main" : name) + ".swift"
  }

  public func write(in folder: URL) throws -> URL {
    guard folder.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
    let destination = folder.appendingPathComponent(filename, isDirectory: false)
    try data.write(to: destination, options: .withoutOverwriting)
    return destination
  }
}
