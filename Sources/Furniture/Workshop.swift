import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

let xAxis = Vector3(1, 0, 0)
let zAxis = Vector3(0, 0, 1)
let seam = Material("Saddle thread", [0.57, 0.33, 0.15], roughness: 0.7)
let bronze = Material("Blackened bronze", [0.046, 0.024, 0.017], metallic: 0.77, roughness: 0.35)

extension Material {
    public static let cognac = Material("Cognac hide", [0.44, 0.117, 0.041], roughness: 0.42, pattern: .leather)
    public static let spruce = Material("Spruce velvet", [0.026, 0.143, 0.125], roughness: 0.76, pattern: .linen)
    public static let flax = Material("Oatmeal linen", [0.78, 0.64, 0.45], roughness: 0.82, pattern: .linen)
    public static let turmeric = Material("Turmeric linen", [0.82, 0.35, 0.038], roughness: 0.71, pattern: .linen)
}

func pad(_ name: String, _ size: Vector3, _ p: Vector3, _ fabric: Material, _ power: Float = 5) -> Node {
    Node(name, geometry: .superellipsoid(size: size, exponent: power), material: fabric).positioned(p)
}
func board(_ name: String, _ size: Vector3, _ p: Vector3, _ wood: Material, _ edge: Float = 0.006) -> Node {
    Node(name, geometry: .box(size: size, bevel: edge, steps: 2), material: wood).positioned(p)
}
func rail(_ name: String, _ a: Vector3, _ b: Vector3, _ radius: Float, _ m: Material, tip: Float = 1) -> Node {
    let h = (b - a).length
    let profile: [Point2] = [[0, 0], [radius * tip, 0], [radius, h], [0, h]]
    var part = Node(name, geometry: .lathe(profile: profile, segments: 16, smooth: false), material: m)
    part.transform.rotation = Quaternion(from: [0, 1, 0], to: b - a)
    return part.positioned(a)
}
func cord(_ name: String, _ path: [Vector3], _ r: Float, _ fabric: Material, steps: Int = 1) -> Node {
    Node(name, geometry: .tube(path: path, radius: r, sides: 8, splineSteps: steps), material: fabric)
}

/// A welt follows the equator of a superellipsoid, including the straight portions.
func welt(_ name: String, _ size: Point2, _ power: Float, _ fabric: Material, _ radius: Float = 0.003) -> Node {
    let path = (0...64).map { i -> Vector3 in
        let a = Float(i % 64) * Float.pi / 32
        let c = cos(a)
        let s = sin(a)
        let r = 0.5 / pow(pow(abs(c), power) + pow(abs(s), power), 1 / power)
        return Vector3(size.x * c * r, 0, size.y * s * r)
    }
    return cord(name, path, radius, fabric)
}
