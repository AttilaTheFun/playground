import Destruction
import Furniture
import Physics
import ShakerMaterials
import ShakerScene

func makeScene(_ inputs: SceneInputs) -> Scene {
    @SceneInput("height", "Vessel height", 0.18...0.55, in: inputs) var height: Float = 0.32
    @SceneInput("angle", "Chair angle", 0...45, unit: "°", step: 1, in: inputs) var angle: Float = 23
    @SceneInput("weight", "Weight", 0.1...3, unit: "kg", in: inputs) var weight: Float = 0.65

    // One box approximates the top. Only the furniture mesh should be visible.
    var support = Node("support", geometry: .box(size: [1.18, 0.04, 0.74]))
        .positioned([0.38, 0.34, 0.45]).collider()
    support.hidden = true

    return Scene("Reading room", camera: Camera(eye: [1.08, 1.18, 2.9], target: [0, 0.65, 0])) {
        Chair(upholstery: .spruce).rotated(angle * .pi / 180, around: [0, 1, 0])
            .positioned([-0.49, 0, -0.27])
        FloorLamp().positioned([0.73, 0, -0.69])
        CoffeeTable().positioned([0.38, 0, 0.45])
        support
        Vase(height: height).material(.porcelain).varnished()
            .physical(mass: weight).destructible(health: 60).positioned([0.63, 0.36, 0.44])
        Node("floor", geometry: .box(size: [14, 0.1, 14])).oak().positioned([0, -0.05, 0]).collider()
        Node("wall", geometry: .box(size: [14, 5, 0.1]), material: Material("Sage", [0.11, 0.18, 0.15]))
            .positioned([0, 2.5, -1.18])
        Node("trim", geometry: .box(size: [14, 0.12, 0.04]), material: .walnut)
            .positioned([0, 0.06, -1.11])
        Node("sun", light: Light(.sun, color: [1, 0.83, 0.65], intensity: 3.4))
            .rotated(0.96, around: [0.13, 0, 1])
    }
}
