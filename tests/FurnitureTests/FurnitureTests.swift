import Foundation
import Furniture
import ShakerGeometry
import ShakerMaterials
import ShakerRendering
import ShakerScene
import Testing

@Test func packageComposition() throws {
    let chair = Chair().oak().varnished().scratched().dusty()
    let scene = Scene("Pair") {
        chair.identified("first")
        Chair().identified("second").positioned([1.3, 0, 0])
    }
    let frame = try Frame(scene)
    #expect(frame.objects.count > 60)
    let first = try #require(scene.node(at: "first/seat"))
    #expect(first.material.pattern == .wood)
    #expect(first.material.layers.map { $0.finish } == [.varnish, .scratches, .dust])
    #expect(scene.node(at: "second/seat")?.material == .cognac)
    #expect(try Scene.decode(scene) == scene)
}

extension Scene {
    fileprivate static func decode(_ scene: Scene) throws -> Scene {
        try JSONDecoder().decode(Scene.self, from: JSONEncoder().encode(scene))
    }
}
