import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// Turned legs, a bowed spindle back and a piped, removable seat.
/// The local origin is on the floor. Positive Z faces the sitter.
public struct Chair: Model {
    public var timber: Material
    public var upholstery: Material
    public init(timber: Material = .walnut, upholstery: Material = .cognac) {
        self.timber = timber
        self.upholstery = upholstery
    }

    private func arc(_ a: Float, _ height: Float, _ reach: Float) -> Vector3 {
        [0.377 * sin(a), height, -reach * cos(a) - 0.005]
    }
    private func side(_ sign: Float) -> Node {
        let foot = Vector3(0.367 * sign, 0, 0.317)
        let back = Vector3(0.347 * sign, 0, -0.34)
        let post = Vector3(0.364 * sign, 0.617, 0.20)
        return Node(sign < 0 ? "left" : "right") {
            rail("foreleg", foot, post, 0.028, timber, tip: 0.67)
            rail("hindleg", back, [0.298 * sign, 0.39, -0.213], 0.029, timber, tip: 0.65)
            rail("sabot", foot, foot + (post - foot) * 0.078, 0.020, .brass)
            rail("rear-sabot", back, back + [0, 0.045, 0.015], 0.020, .brass)
            board("armrest", [0.086, 0.049, 0.345], [0.367 * sign, 0.615, 0.128], timber, 0.022)
            rail("pin", [0.365 * sign, 0.618, 0.2], [0.365 * sign, 0.641, 0.2], 0.009, .brass)
        }
    }
    public var node: Node {
        Node("chair", name: "Spindle lounge") {
            side(-1)
            side(1)
            pad("seat-frame", [0.764, 0.077, 0.691], [0, 0.305, 0], timber, 4.5)
            pad("seat", [0.677, 0.174, 0.619], [0, 0.398, 0.031], upholstery, 4.5)
            welt("piping", [0.677, 0.619], 4.5, seam).positioned([0, 0.398, 0.031])
            for i in 0...22 {
                let a = (Float(i) / 22 - 0.5) * 3.2
                rail(
                    "spindle-" + String(i), arc(a, 0.31, 0.319), arc(a, 0.63 + 0.165 * cos(a), 0.406), 0.012,
                    timber, tip: 0.88)
            }
            cord(
                "crest",
                (0...22).map { i in
                    let a = (Float(i) / 22 - 0.5) * 3.2
                    return arc(a, 0.62 + 0.177 * cos(a), 0.406)
                }, 0.031, timber, steps: 3)
            pad("back", [0.574, 0.4, 0.139], [0, 0.61, -0.232], upholstery, 3.3).rotated(-0.29, around: xAxis)
            welt("back-piping", [0.574, 0.4], 3.3, seam).rotated(.pi / 2 - 0.29, around: xAxis)
                .positioned([0, 0.61, -0.232])
        }
    }
}
