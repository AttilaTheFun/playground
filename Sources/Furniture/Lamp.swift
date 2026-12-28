import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

public struct FloorLamp: Model {
    public var lit: Bool
    public init(lit: Bool = true) { self.lit = lit }
    public var node: Node {
        let linen = Material(
            "Pleated shade", [0.86, 0.56, 0.28], roughness: 0.88,
            emission: lit ? [1.9, 0.81, 0.25] : .zero, pattern: .linen)
        let trim = Material("Binding", [0.48, 0.24, 0.08], emission: lit ? [0.44, 0.15, 0.028] : .zero)
        return Node("lamp", name: "Lantern floor lamp") {
            Node(
                "base",
                geometry: .lathe(profile: [
                    [0, 0], [0.194, 0], [0.201, 0.009], [0.19, 0.039], [0.05, 0.048], [0, 0.048],
                ]), material: bronze)
            rail("standard", [0, 0.04, 0], [0, 1.694, 0], 0.015, .brass)
            rail("grip", [0, 0.34, 0], [0, 0.963, 0], 0.024, .walnut)
            rail("socket", [0, 1.283, 0], [0, 1.385, 0], 0.037, bronze)
            Node(
                "shade",
                geometry: .lathe(
                    profile: [
                        [0.251, 1.297], [0.182, 1.713], [0.177, 1.713], [0.246, 1.297], [0.251, 1.297],
                    ], segments: 64, smooth: false), material: linen)
            for i in 0..<56 {
                let angle = 2 * Float.pi * Float(i) / 56
                rail("pleat-" + String(i), [0.251, 1.297, 0], [0.182, 1.713, 0], 0.0021, trim).rotated(angle)
                    .positioned([0.251 * cos(angle), 1.297, -0.251 * sin(angle)])
            }
            Node("hem", geometry: .torus(radius: 0.251, tube: 0.005), material: trim).positioned([0, 1.297, 0])
            Node("rim", geometry: .torus(radius: 0.182, tube: 0.005), material: trim).positioned([0, 1.713, 0])
            Node("finial", geometry: .sphere(radius: 0.022), material: .brass).positioned([0, 1.719, 0])
            if lit {
                Node("pool", light: Light(.point, color: [1, 0.53, 0.22], intensity: 0.91, radius: 0.104))
                    .positioned([0, 1.24, 0.09])
            }
        }
    }
}
