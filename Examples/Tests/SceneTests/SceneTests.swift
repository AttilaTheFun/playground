import ShakerRendering
import Testing
@testable import FallingVase
@testable import LivingRoom
@testable import PocketWatch

@Test func furnishedRoom() throws {
    let scene = LivingRoom.scene()
    #expect(scene.name == "Sunday afternoon")
    #expect(try Frame(scene).objects.count >= 700)
    #expect(scene.node(at: "seating/table/espresso/cup") != nil)
    #expect(scene.node(at: "seating/table")?.children == LivingRoom.table.children)
    #expect(scene.node(at: "print")?.children == LivingRoom.art.children)
}

@Test func watchMovement() throws {
    let watch = PocketWatch.scene()
    #expect(watch.node(at: "watch/case") == PocketWatch.housing)
    #expect(watch.node(at: "watch/crown") == PocketWatch.crown)
    #expect(watch.node(at: "leather") == PocketWatch.backdrop)
    let film = PocketWatch.film()
    try film.validate(for: watch)
    let next = try film.pose(watch, at: 4)
    #expect(next.camera != watch.camera)
    let path = "watch/hands/second"
    #expect(next.node(at: path)?.transform != watch.node(at: path)?.transform)
}

@Test func reversibleImpact() throws {
    let fall = Fall()
    let before = try fall.scene(at: 0, impulse: 1.25)
    let after = try fall.scene(at: 1.5, impulse: 1.25)
    let vase = try #require(Countertop.scene().node(at: "vase"))
    #expect(before.node(at: "vase") == vase)
    #expect(after.node(at: "vase") == nil)
    #expect(try fall.scene(at: 0, impulse: 1.25) == before)
    #expect(try fall.scene(at: 1.5, impulse: 1.25) == after)
    #expect(try fall.scene(at: 1.5, impulse: 0.3).node(at: "vase") != nil)
}
