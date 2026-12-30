#if !SWIFT_PACKAGE
  import Foundation
  import ShakerMCP
  import Testing

  /// Use the complete generated App.swift for every template, including
  /// its imports and wrapper. Keep one successful session alive while the
  /// compiler sees the remaining sources.
  @Test func seededProjectsThroughFTLS() throws {
    let folder = URL(fileURLWithPath: "apple/shaker_ios_application/samples")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".swift") }.sorted()
    let expected = try JSONDecoder().decode(
      [String: String].self,
      from: Data(contentsOf: URL(fileURLWithPath: "tests/remix/Templates.json")))
    #expect(files == expected.keys.sorted())
    let player = GamePlayer(executable: shakerBinary)
    var count = 0
    func tap() throws {
      let id = try #require(player.screen?.buttons.first(where: { $0.label == "Tap me" })?.id)
      let result = try player.runScreen(tap: id)
      count += 1
      #expect(result.labels.contains("Tapped \(count) times"))
    }
    func open(_ file: String) throws -> ScreenFrame {
      let bytes = try Data(contentsOf: folder.appendingPathComponent(file))
      #expect(ScreenFrame.recognizes(bytes))
      return try player.runScreen(source: bytes, reset: true)
    }
    let counter = "Counter.swift"
    let first = try open(counter)
    #expect(first.screen == expected[counter])
    try tap()
    for file in files where file != counter {
      let reason = try #require(expected[file])
      do {
        let result = try open(file)
        #expect(
          result.screen == reason,
          "New FTLS coverage for \(file). Check interactions before updating Templates.json.")
        _ = try open(counter)
        count = 0
      } catch {
        let message = String(describing: error)
        #expect(
          message.contains("Input.swift:") && message.hasSuffix("error: " + reason),
          "Unexpected FTLS result for \(file): \(message)")
      }
      // Even a failed reset must preserve the previous module and state.
      try tap()
    }
  }
#endif
