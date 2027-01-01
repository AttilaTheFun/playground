#if !SWIFT_PACKAGE
  import Foundation
  import ShakerMCP
  import Testing

  /// A rejected single-file build must preserve the last working module
  /// and all state. The stock compiler separately links these same inputs.
  @Test func exampleInputsThroughFTLS() throws {
    let root = URL(fileURLWithPath: "tests/fixtures/swiftui")
    let folder = root.appendingPathComponent("apps")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".swift") }.sorted()
    let expected = try JSONDecoder().decode(
      [String: String].self,
      from: Data(contentsOf: root.appendingPathComponent("Diagnostics.json")))
    #expect(files == expected.keys.sorted())
    let player = GamePlayer(executable: shakerBinary)
    var count = 0
    func tap() throws {
      let id = try #require(player.screen?.buttons.first(where: { $0.label == "Tap me" })?.id)
      let result = try player.runScreen(tap: id)
      count += 1
      #expect(result.labels.contains("Tapped \(count) times"))
    }
    func open(_ file: URL) throws -> ScreenFrame {
      let bytes = try Data(contentsOf: file)
      #expect(ScreenFrame.recognizes(bytes))
      return try player.runScreen(source: bytes, reset: true)
    }
    let fixture = root.appendingPathComponent("TapState.swift")
    let first = try open(fixture)
    #expect(first.screen == "TapState")
    try tap()
    for file in files {
      let reason = try #require(expected[file])
      do {
        let result = try open(folder.appendingPathComponent(file))
        #expect(
          result.screen == reason,
          "New FTLS coverage for \(file). Check interactions before updating Diagnostics.json.")
        _ = try open(fixture)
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
