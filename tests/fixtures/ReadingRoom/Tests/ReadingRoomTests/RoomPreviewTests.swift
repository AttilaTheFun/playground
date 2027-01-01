import Testing
#if SWIFT_PACKAGE
@testable import ReadingRoom
#endif

@Test func scrubbingRebuildsTheAuthoredRoomAndRespectsVaseWeight() async throws {
    var preview = RoomPreview()
    let original = try preview.scene()
    let before = try await preview.frame()
    #expect(before.1.map(\.id) == ["height", "angle", "weight"])
    let still = try await RoomPreview.render(before.0, width: 60, samples: 1)
    #expect(still.height == 40)
    #expect(Set(still.rgb).count > 20)

    preview.tick = 135
    let aftermath = try preview.scene()
    #expect(aftermath.roots.count > original.roots.count)
    let after = try await preview.frame()
    let broken = try await RoomPreview.render(after.0, width: 60, samples: 1)
    #expect(broken != still)
    preview.tick = 0
    #expect(try preview.scene() == original)
    preview.tick = 135
    #expect(try preview.scene() == aftermath)
    preview.values["weight"] = 2.5
    let heavy = try preview.scene()
    #expect(heavy.roots.count == original.roots.count)
    #expect(heavy.inputs?.first { $0.id == "weight" }?.value == 2.5)
}
