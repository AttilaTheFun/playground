/// Limit text shaping work on a single screen, even for a file with no
/// newlines. Both sides of a page break use the same UTF-8 scalar boundary.
public struct SourcePage: Sendable {
  public let index: Int
  public let count: Int
  public let text: String

  /// A short file can still be thousands of empty lines. Bound the height
  /// of each individual Text as well as the number of bytes per page.
  public var blocks: [String] {
    var result: [String] = []
    var start = text.utf8.startIndex
    var lines = 0
    for i in text.utf8.indices where text.utf8[i] == 10 {
      lines += 1
      if lines == 192 {
        result.append(String(decoding: text.utf8[start..<i], as: UTF8.self))
        start = text.utf8.index(after: i)
        lines = 0
      }
    }
    result.append(String(decoding: text.utf8[start...], as: UTF8.self))
    return result
  }

  public init(_ source: String, index requested: Int) {
    let bytes = source.utf8
    let size = 2048
    let pages = max(1, (bytes.count + size - 1) / size)
    count = pages
    index = min(max(0, requested), pages - 1)
    func boundary(_ page: Int) -> String.UTF8View.Index {
      if page == 0 { return bytes.startIndex }
      if page == pages { return bytes.endIndex }
      let end = bytes.index(bytes.startIndex, offsetBy: page * size)
      let start = bytes.index(end, offsetBy: -160)
      if let newline = bytes[start..<end].lastIndex(of: 10) {
        return bytes.index(after: newline)
      }
      var position = end
      while bytes[position] & 0xc0 == 0x80 { bytes.formIndex(before: &position) }
      return position
    }
    text = String(decoding: bytes[boundary(index)..<boundary(index + 1)], as: UTF8.self)
  }
}
