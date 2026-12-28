import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

public struct Cushion: Model {
    public var fabric: Material
    public init(_ fabric: Material = .flax) { self.fabric = fabric }
    public var node: Node {
        Node("pillow", name: "Piped cushion") {
            pad("shell", [0.48, 0.46, 0.21], .zero, fabric, 2.94)
            welt("cord", [0.48, 0.46], 2.94, fabric, 0.005).rotated(.pi / 2, around: xAxis)
        }
    }
}

public struct Sofa: Model {
    public var fabric: Material
    public var timber: Material
    public init(fabric: Material = .spruce, timber: Material = .walnut) {
        self.fabric = fabric
        self.timber = timber
    }
    private func end(_ side: Float) -> Node {
        Node(side < 0 ? "left" : "right") {
            for sign: Float in [-1, 1] {
                let bottom = Vector3(1.13 * side, 0, 0.396 * sign)
                let top = Vector3(1.08 * side, 0.218, 0.345 * sign)
                rail(sign < 0 ? "back" : "front", bottom, top, 0.044, timber, tip: 0.68)
                rail(sign < 0 ? "heel" : "toe", bottom, bottom + (top - bottom) * 0.18, 0.033, .brass)
            }
            pad("arm", [0.21, 0.45, 0.93], [1.152 * side, 0.466, 0.005], fabric, 7.5)
            welt("piping", [0.45, 0.93], 7.5, fabric).rotated(.pi / 2, around: zAxis).positioned([
                1.152 * side, 0.466, 0.005,
            ])
        }
    }
    private func section(_ i: Int) -> Node {
        Node("bay-" + String(i)) {
            pad("seat", [0.704, 0.205, 0.785], [0, 0.377, 0.089], fabric, 6.7)
            welt("edge", [0.704, 0.785], 6.7, fabric, 0.0045).positioned([0, 0.377, 0.089])
            pad("back", [0.713, 0.596, 0.211], [0, 0.633, -0.273], fabric, 6.2).rotated(-0.16, around: xAxis)
            welt("seam", [0.713, 0.596], 6.2, fabric, 0.004).rotated(.pi / 2 - 0.16, around: xAxis).positioned([
                0, 0.633, -0.273,
            ])
            for j in 0..<3 {
                let x = Float(j - 1) * 0.197
                Node(
                    "tuft-" + String(j), geometry: .sphere(radius: 0.022, segments: 12, rings: 6), material: fabric
                )
                .scaled([1, 1, 0.45]).positioned([x, 0.687, -0.175])
            }
        }.positioned([Float(i - 1) * 0.701, 0, 0])
    }
    public var node: Node {
        Node("sofa", name: "Three-seat sofa") {
            board("frame", [2.447, 0.092, 0.899], [0, 0.187, 0], timber, 0.022)
            board("inlay", [2.416, 0.011, 0.859], [0, 0.137, 0], .brass, 0.004)
            pad("base", [2.46, 0.119, 0.901], [0, 0.248, 0], fabric, 9)
            pad("shell", [2.474, 0.622, 0.192], [0, 0.534, -0.4], fabric, 7)
            end(-1)
            end(1)
            for i in 0..<3 { section(i) }
        }
    }
}

public struct CoffeeTable: Model {
    public var timber: Material
    public init(timber: Material = .walnut) { self.timber = timber }
    public var node: Node {
        Node("coffee-table", name: "Reeded low table") {
            Node(
                "top",
                geometry: .lathe(
                    profile: [
                        [0, -0.048], [0.399, -0.048], [0.426, -0.021], [0.433, -0.012], [0.432, -0.005],
                        [0.424, 0], [0, 0],
                    ], segments: 80, smooth: false), material: timber
            ).varnished()
                .scaled([1.53, 1, 1]).positioned([0, 0.36, 0])
            for side: Float in [-1, 1] {
                Node(side < 0 ? "left" : "right") {
                    Node("core", geometry: .cylinder(radius: 0.114, height: 0.284), material: timber)
                        .positioned([0, 0.17, 0])
                    Node("foot", geometry: .cylinder(radius: 0.111, height: 0.032), material: bronze)
                        .positioned([0, 0.016, 0])
                    Node("binding", geometry: .cylinder(radius: 0.129, height: 0.009), material: .brass)
                        .positioned([0, 0.058, 0])
                    for j in 0..<26 {
                        let a = Float(j) * Float.pi / 13
                        Node(
                            "reed-" + String(j), geometry: .cylinder(radius: 0.014, height: 0.284, segments: 10),
                            material: timber
                        )
                        .positioned([0.114 * sin(a), 0.17, 0.114 * cos(a)])
                    }
                }.positioned([side * 0.334, 0, 0])
            }
        }
    }
}
