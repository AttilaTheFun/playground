import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

extension LivingRoom {
    static func palm(_ id: String, ceramic: Material) -> Node {
        let stem = Material("Stem", [0.088, 0.137, 0.018], roughness: 0.84)
        let pot: [Point2] = [
            [0, 0], [0.134, 0], [0.148, 0.036], [0.185, 0.31], [0.191, 0.314], [0.19, 0.33], [0.174, 0.33],
            [0.17, 0.28], [0, 0.28],
        ]
        return Node(id, name: "Bird of paradise") {
            Node("planter", geometry: .lathe(profile: pot), material: ceramic)
            Node("soil", geometry: .cylinder(radius: 0.171, height: 0.009), material: ink).positioned([
                0, 0.294, 0,
            ])
            for i in 0..<17 {
                let angle = Float(i) * 2.4
                let k = Float(i) / 16
                let height = 0.219 + 0.645 * k
                let reach = 0.24 - 0.165 * k
                Node("shoot-" + String(i)) {
                    Node(
                        "stem",
                        geometry: .tube(
                            path: [[0.032, 0.293, 0], [0.054, 0.39, 0], [reach, 0.3 + height, 0]], radius: 0.005,
                            sides: 6, splineSteps: 4), material: stem)
                    leaf(i).rotated(angle * 0.76)
                        .rotated(-1.51 + 1.17 * k, around: roll).positioned([reach, 0.3 + height, 0])
                }.rotated(angle)
            }
        }
    }
    private static func leaf(_ i: Int) -> Node {
        let green = 0.109 + 0.056 * cos(Float(i) * 5.2)
        let material = Material("Jade", [0.028 + green * 0.14, green, 0.018], roughness: 0.47)
        let vein = Material("Midrib", [0.14, 0.232, 0.04], roughness: 0.7)
        let blade: [Point2] = [
            [0, 0], [0.041, 0.025], [0.07, 0.081], [0.088, 0.17], [0.084, 0.269], [0.057, 0.369], [0.026, 0.431],
            [0, 0.467],
        ]
        return Node("leaf") {
            Node("blade", geometry: .lathe(profile: blade, segments: 14), material: material).scaled([1, 1, 0.119])
            Node(
                "vein",
                geometry: .tube(
                    path: [[0, 0, 0], [0, 0.09, 0.008], [0, 0.23, 0.011], [0, 0.375, 0.006]], radius: 0.0019,
                    sides: 6), material: vein)
        }.scaled(0.83 + 0.18 * cos(Float(i) * 2.06))
    }

    static var sprigs: Node {
        let leaf = Material("Olive", [0.137, 0.19, 0.056], roughness: 0.62)
        return Node("sprigs", name: "Olive branches") {
            for i in 0..<4 {
                let axis = Vector3(
                    Float(i - 2) * 0.074, 0.233 + 0.06 * cos(Float(i)), 0.087 * sin(Float(i) * 2.13))
                Node("branch-" + String(i)) {
                    Node(
                        "twig", geometry: .tube(path: [.zero, axis], radius: 0.0018, sides: 6), material: .walnut)
                    for j in 0..<7 {
                        let sign: Float = j % 2 == 0 ? 1 : -1
                        Node(
                            "blade-" + String(j), geometry: .sphere(radius: 0.034, segments: 10, rings: 6),
                            material: leaf
                        )
                        .scaled([0.361, 1, 0.155]).rotated(Float(j) * 1.47).rotated(sign * 0.86, around: roll)
                        .positioned(axis * (0.24 + 0.123 * Float(j)) + Vector3(-sign * 0.018, 0.013, 0))
                    }
                }
            }
        }
    }

    static var skyline: Node {
        Node("waterfront", name: "Across the bay") {
            for i in 0..<20 {
                let x = Float(i)
                let h = 1.78 + 1.58 * sin(x * 31.91) + 0.4 * cos(x * 5.63)
                let c = 0.051 * sin(x * 9.0)
                let m = Material(
                    "Distant haze", [0.187 + c, 0.29 + c, 0.37 + c], emission: [0.25 + c, 0.36 + c, 0.451 + c])
                slab(
                    "tower-" + String(i), [1, 5 + h, 0.758],
                    [-10 - 1.74 * cos(2.46 * x), (h - 5) * 0.5, -12 + x * 0.732], m)
            }
            slab(
                "water", [7, 0.1, 29], [-7.1, -1.021, -2.08],
                Material("Bay", [0.22, 0.48, 0.62], emission: [0.2, 0.25, 0.34]))
        }
    }
}
