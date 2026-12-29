import Furniture
import ShakerDocument
import ShakerGeometry
import ShakerMaterials
import ShakerRendering
import ShakerScene

public enum Catalog {
    public static var builtins: ModelLibrary {
        get throws { try ModelLibrary(FurnitureLibrary.assets) }
    }

    public struct Description: Encodable, Sendable {
        public let id: String
        public let title: String
        public let style: String
        public let finish: String
        public let swift: String
        public let bounds: Bounds
        public let triangles: Int
        public let meshes: Int
    }

    public static func describe(_ library: ModelLibrary) throws -> [Description] {
        try library.assets.flatMap { asset in
            try asset.styles.map { style in
                let node = try asset.instance(style: style.id)
                let frame = try Frame(Scene(asset.title) { node })
                return Description(
                    id: asset.id, title: asset.title, style: style.id, finish: style.title,
                    swift: "import " + asset.module + "\nlet model = " + style.expression,
                    bounds: try bounds(frame), triangles: frame.triangleCount, meshes: frame.objects.count)
            }
        }
    }

    static func bounds(_ frame: Frame) throws -> Bounds {
        guard let first = frame.objects.first, let point = first.mesh.vertices.first else {
            throw SceneError.invalidDocument
        }
        var bounds = Bounds(first.basis.point(point.position))
        for object in frame.objects {
            for vertex in object.mesh.vertices { bounds.include(object.basis.point(vertex.position)) }
        }
        return bounds
    }

    /// Register the centre of the footprint at the chosen world point. Use
    /// the actual mesh minimum, including tilted legs and decorative feet.
    public static func place(
        _ asset: ModelAsset, in scene: Scene, at point: Vector3, id: String? = nil,
        style: String? = nil, yaw: Float = 0, scale: Float = 1
    ) throws -> Node {
        guard point.finite, yaw.isFinite, scale.isFinite, scale > 0 else {
            throw SceneError.invalidField("placement")
        }
        var node = try asset.instance(style: style).rotated(yaw).scaled(scale)
        let reserved = Set(scene.roots.map(\.id))
        if let id {
            guard !id.isEmpty, !id.contains("/") else { throw SceneError.invalidNode(id) }
            guard !reserved.contains(id) else { throw SceneError.duplicateID(id) }
            node.id = id
        } else if reserved.contains(node.id) {
            let stem = node.id
            var number = 2
            while reserved.contains(stem + "-" + String(number)) { number += 1 }
            node.id = stem + "-" + String(number)
        }
        let box = try bounds(Frame(Scene(asset.title) { node }))
        node.transform.position += point - Vector3(box.center.x, box.minimum.y, box.center.z)
        return node
    }

    public static func restyle(_ node: Node, path: String, style: String, in library: ModelLibrary) throws -> Edit
    {
        guard let source = node.asset else { throw SceneError.invalidNode(path) }
        let replacement = try library.asset(source.id).restyled(node, to: style)
        return .replace(path: path, node: replacement)
    }

    public static func studio() -> Scene {
        let plaster = Material("Chalk", [0.42, 0.375, 0.32], roughness: 0.88)
        let floor = Material(
            "Warm limestone", [0.53, 0.474, 0.41], roughness: 0.6, pattern: .marble, frequency: 0.31)
        return Scene(
            "Atelier", camera: Camera(eye: [2.24, 1.82, 4.6], target: [0, 0.51, 0], verticalFOV: 0.58),
            background: [0.48, 0.55, 0.7]
        ) {
            Node("floor", geometry: .box(size: [20, 0.1, 20]), material: floor).positioned([0, -0.05, 0])
            Node("wall", geometry: .box(size: [20, 8, 0.1]), material: plaster).positioned([0, 3.99, -2.3])
            Node("sun", light: Light(.sun, color: [1, 0.84, 0.71], intensity: 2.3, radius: 0.11))
                .rotated(0.72, around: [0, 0, 1]).rotated(0.72, around: [0, 1, 0])
            Node("softbox", light: Light(.point, color: [0.76, 0.86, 1], intensity: 4.8, radius: 0.6))
                .positioned([2.5, 2.4, 1.1])
        }
    }
}
