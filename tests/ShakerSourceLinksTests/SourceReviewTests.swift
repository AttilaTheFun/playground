import Foundation
import ShakerSourceLinks
import Testing

@Test func pageBoundariesPreserveAllBytesInLongFiles() {
  for text in ["", String(repeating: "// Snow\n", count: 8300), String(repeating: "\n", count: 4096),
               String(repeating: "a", count: 2047) + "雪",
               String(repeating: "雪🎿\u{301}", count: 4000),
               String(repeating: "x", count: 65_536)] {
    let first = SourcePage(text, index: -1)
    #expect(first.index == 0)
    #expect(SourcePage(text, index: Int.max).index == first.count - 1)
    let parts = (0..<first.count).map { index in
      let page = SourcePage(text, index: index)
      #expect(page.blocks.allSatisfy { $0.utf8.filter { $0 == 10 }.count < 192 })
      return page.blocks.joined(separator: "\n")
    }
    #expect(parts.allSatisfy { $0.utf8.count <= 2208 })
    #expect(parts.joined().utf8.elementsEqual(text.utf8))
  }
}

@Test func oversizedFileKeepsAllBytesAndNeverReplacesAnExistingExport() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: folder) }
  let source = Data(("// " + String(repeating: "雪", count: 22_000)).utf8)
  let copy = SwiftFileCopy(data: source, projectName: "Winter Run.swift")
  #expect(throws: SourceArchive.Failure.invalidSource) { try SourceArchive(source) }
  let url = try copy.write(in: folder)
  #expect(url.lastPathComponent == "Winter Run.swift")
  #expect(throws: (any Error).self) {
    try SwiftFileCopy(data: Data("different".utf8), projectName: "Winter Run").write(in: folder)
  }
  #expect(try Data(contentsOf: url) == source)
  for name in ["..", "../Run", "Folder/../Run", "A:B", String(repeating: "雪", count: 256)] {
    let file = SwiftFileCopy(data: source, projectName: name)
    #expect(file.filename.hasSuffix(".swift"))
    #expect(!file.filename.contains("/"))
    #expect(file.filename.utf8.count <= 206)
  }
}

@Test func noAccountShareBindsPlayerAndExactSavedSource() throws {
  let player = try #require(SourcePlayer("https://example.org/shaker/play/"))
  let data = Data("// café\nlet score = 17".utf8)
  let review = try SourceReview(bytes: data, player: player)
  #expect(!review.requiresEscaping)
  #expect(review.display.utf8.elementsEqual(data))
  let url = try review.link(ifCurrent: data)
  let expected = try SourceArchive(data)
  #expect(url.absoluteString == player.address + expected.fragment)
  #expect(url.query == nil)
  let changed = Data("// cafe\u{301}\nlet score = 17".utf8)
  #expect(throws: SourceReview.Failure.changed) { try review.link(ifCurrent: changed) }
  #expect(throws: SourceReview.Failure.changed) { try review.link(ifCurrent: nil) }
  for bad in [Data(), Data([0]), Data([0xff]), Data(repeating: 65, count: 65537)] {
    #expect(throws: SourceArchive.Failure.invalidSource) { try SourceReview(bytes: bad, player: player) }
  }
}

@Test func controlCharactersAreVisibleOnlyInTheReview() throws {
  let player = try #require(SourcePlayer("http://127.0.0.1:8080/"))
  let bytes = Data("// \u{202e}\u{200B}\r\nlet name = \"A\"".utf8)
  let review = try SourceReview(bytes: bytes, player: player)
  #expect(review.requiresEscaping)
  #expect(review.display.contains(#"\u{202E}\u{200B}\u{D}"#))
  let archive = try SourceArchive(bytes)
  #expect(try review.link(ifCurrent: bytes).absoluteString == player.address + archive.fragment)
  let file = SwiftFileCopy(data: bytes, projectName: "Run\u{202e}.swift")
  #expect(!file.filename.contains("\u{202e}"))
}

@Test func onlyMissingNativeOverrideUsesThePublishedPlayer() throws {
  let published = try #require(SourcePlayer.native(override: nil))
  #expect(published.address == "https://attilathefun.github.io/shaker/play/")
  let local = "http://127.0.0.1:8080/play/"
  #expect(SourcePlayer.native(override: local)?.address == local)
  #expect(SourcePlayer.native(override: "") == nil)
  #expect(SourcePlayer.native(override: "https://example.org/?secret") == nil)
}

@Test func shareRejectsUntrustedDestinationForms() {
  for address in ["file:///private", "http://example.org", "https://a:b@example.org/",
                  "https://example.org/#swift=old", "https://example.org/?secret", "https://x/a/../b"] {
    #expect(SourcePlayer(address) == nil)
  }
}
