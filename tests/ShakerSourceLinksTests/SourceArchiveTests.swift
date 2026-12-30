import Foundation
import ShakerSourceLinks
import Testing

@Test func sourceLimitsAndEncoding() throws {
  for bad in [Data(), Data([0]), Data([0xff]), Data(repeating: 65, count: 65537)] {
    #expect(throws: SourceArchive.Failure.invalidSource) { try SourceArchive(bad) }
  }
  let text = Data(repeating: 65, count: 65536)
  let result = try SourceArchive(text)
  #expect(result.compressedBytes < 200)
  #expect(result.fragment.hasPrefix("#swift=H4sI"))
  #expect(!result.fragment.dropFirst(7).contains { "+/=".contains($0) })
  #expect(try SourceArchive(text).fragment == result.fragment)
  let one = try SourceArchive(Data("// Café".utf8))
  let two = try SourceArchive(Data("// Cafe\u{301}".utf8))
  #expect(one.fragment != two.fragment)
}
