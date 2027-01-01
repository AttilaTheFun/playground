#if canImport(ShakerRendering) && canImport(ShakerOffline)
import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerOffline
import ShakerRendering
import ShakerScene
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// Render only the static scene projection. The original source, including
/// dynamic children, physics and custom systems, is never executed here.
struct StudioEditorScene: Sendable {
    let sites: [StudioDocument.Site]
    let nodes: [Node]
    let frame: Frame
    let context: StudioDocument.Companion?
    private let bounds: Bounds
    private let objectBounds: [Bounds]

    init(_ sites: [StudioDocument.Site], cache: inout MeshCache, context: StudioDocument.Companion? = nil) throws {
        self.sites = sites
        self.context = context
        var budget = 400_000
        var objects = [Node]()
        let paint = try context?.paint() ?? []
        for (i, site) in sites.enumerated() {
            let sample = site.nodeID.flatMap { context?.anchorMaterials[$0] }.flatMap {
                paint.indices.contains($0) ? paint[$0] : nil
            }
            let node = try site.previewNode(id: "object\(i)", original: sample)
            let segments = Int(site["segments"] ?? 48)
            switch site.shape {
            case "box": budget -= 12 * (2 * Int(site["steps"] ?? 3) + 1) * (2 * Int(site["steps"] ?? 3) + 1)
            case "sphere": budget -= segments * Int(site["rings"] ?? 16) * 2
            case "torus": budget -= segments * Int(site["sides"] ?? 12) * 2
            case "cylinder": budget -= segments * 6
            default: budget -= segments * 160
            }
            guard budget >= 0 else { throw SceneError.budgetExceeded }
            objects.append(node)
        }
        nodes = objects
        let companions = try context?.previewNodes(paint: paint, budget: &budget) ?? []
        let scene = ShakerScene.Scene("Studio", background: [0.17, 0.19, 0.23]) {
            objects
            companions
            Node("key", light: Light(.sun, color: [1, 0.91, 0.82], intensity: 2.1))
                .rotated(0.71, around: [0, 0, 1]).rotated(0.65, around: [0, 1, 0])
            Node("fill", light: Light(.sun, color: [0.65, 0.82, 1], intensity: 0.8))
                .rotated(-1.1, around: [0, 0, 1]).rotated(0.3, around: [0, 1, 0])
            Node("front", light: Light(.sun, color: [1, 0.96, 0.91], intensity: 0.72))
                .rotated(1.30, around: [1, 0, 0]).rotated(-0.18)
        }
        let built = try Frame(scene, cache: &cache)
        frame = built
        objectBounds = try built.objects.map { object in
            guard let first = object.mesh.vertices.first else { throw SceneError.invalidNode(object.path) }
            var box = Bounds(object.basis.point(first.position))
            for vertex in object.mesh.vertices.dropFirst() { box.include(object.basis.point(vertex.position)) }
            return box
        }
        guard var total = objectBounds.first else { throw SceneError.invalidField("geometry") }
        for box in objectBounds.dropFirst() {
            total.include(box.minimum)
            total.include(box.maximum)
        }
        bounds = total
    }

    /// Prefer an assembly view. Large floors and walls can dwarf the selected
    /// model, so start close to it in an architectural setting.
    func home(_ id: String, aspect: Float) -> Camera {
        if let i = sites.firstIndex(where: { $0.id == id }),
           bounds.size.length > 10 * objectBounds[i].size.length {
            return focus(id, from: Camera(), aspect: aspect)
        }
        let size = bounds.size
        let flat = size.z < min(size.x, size.y) * 0.42
        let camera = flat ? Camera(eye: [0.08, 0.06, 1], target: .zero) : Camera()
        return frameAll(from: camera, aspect: aspect)
    }

    /// Fit in camera space so a thin, wide model also fits a portrait window.
    /// A point must fit the field of view at its own depth from the eye.
    func frameAll(from camera: Camera, aspect: Float) -> Camera {
        guard camera.isValid, aspect.isFinite, aspect > 0 else { return camera }
        let center = bounds.center
        let vertical = camera.vertical
        let right = camera.right
        let forward = camera.forward
        let slope = tan(camera.verticalFOV * 0.5)
        var distance: Float = 0.02
        for box in objectBounds {
            for corner in 0..<8 {
                let delta = Vector3(corner & 1 == 0 ? box.minimum.x : box.maximum.x,
                                    corner & 2 == 0 ? box.minimum.y : box.maximum.y,
                                    corner & 4 == 0 ? box.minimum.z : box.maximum.z) - center
                let extent = max(abs(dot(delta, right)) / aspect, abs(dot(delta, vertical)))
                distance = max(distance, 1.13 * extent / slope - dot(delta, forward))
            }
        }
        var result = camera
        result.target = center
        result.eye = center - forward * distance
        return result
    }

    func focus(_ id: String, from camera: Camera, aspect: Float) -> Camera {
        guard let i = sites.firstIndex(where: { $0.id == id }) else { return camera }
        return frame.focus(nodes[i].id, from: camera, aspect: aspect) ?? camera
    }

    func pick(_ point: Point2, camera: Camera, viewport: Point2) throws -> String? {
        guard let hit = try hit(point, camera: camera, viewport: viewport), case .editable(let id) = hit
        else { return nil }
        return id
    }

    enum Hit {
        case editable(String)
        case context(String)
    }

    func hit(_ point: Point2, camera: Camera, viewport: Point2) throws -> Hit? {
        let ray = camera.ray(at: point / viewport, aspect: viewport.x / viewport.y)
        guard let hit = try RayIndex(frame).firstHit(ray) else { return nil }
        if hit.index < sites.count { return .editable(sites[hit.index].id) }
        return context.map { .context($0.instances[hit.index - sites.count].path) }
    }

    func handle(for id: String, tool: TransformTool, axis: Int, camera: Camera, viewport: Point2) -> Handle? {
        guard let i = sites.firstIndex(where: { $0.id == id }) else { return nil }
        return Handle(axis: axis, tool: tool, node: nodes[i].transform, parent: Basis(), camera: camera,
                      viewport: viewport)
    }

    func render(camera: Camera, viewport: Point2) async throws -> Data {
        let scale = min(1, 720 / max(viewport.x, viewport.y))
        let options = RenderOptions(width: max(1, Int(viewport.x * scale)), height: max(1, Int(viewport.y * scale)),
                                    samples: 1, bounces: 0, ambient: 0.7, workers: 1)
        let renderer = try Renderer(frame, options: options)
        return try await renderer.render(camera: camera).png()
    }
}

private extension StudioDocument.Companion {
    func paint() throws -> [Material] {
        let decoder = JSONDecoder()
        return try materials.map { try decoder.decode(Material.self, from: Data($0.utf8)) }
    }

    /// Bound every tessellation count before handing data to the mesher.
    /// Charge shared geometry once per visible instance for ray tracing.
    func previewNodes(paint: [Material], budget: inout Int) throws -> [Node] {
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ type: T.Type, _ records: [String]) throws -> [T] {
            try records.map { try decoder.decode(type, from: Data($0.utf8)) }
        }
        let shapes = try decode(Geometry.self, geometries)
        let costs: [Int] = try shapes.map { shape in
            switch shape {
            case let .box(_, bevel, n) where (1...16).contains(n):
                return bevel == 0 ? 12 : 12 * (2 * n + 1) * (2 * n + 1)
            case let .cylinder(_, _, n) where (3...256).contains(n): return n * 6
            case let .sphere(_, n, m), let .torus(_, _, n, m):
                guard (3...256).contains(n), (3...128).contains(m) else { throw SceneError.budgetExceeded }
                return n * m * 2
            case let .lathe(profile, n, _) where profile.count <= 128 && (3...256).contains(n):
                return profile.count * n * 2
            case let .tube(points, _, n, steps) where points.count <= 256 && (3...64).contains(n) && (1...16).contains(steps):
                return (points.count * steps + 2) * n * 2
            case let .extrude(points, _) where points.count <= 128: return 4 * points.count
            case let .spurGear(wheel) where (12...128).contains(wheel.teeth): return 96 * wheel.teeth
            default: throw SceneError.invalidDocument
            }
        }
        let poses = try decode(Transform.self, transforms)
        guard paint.allSatisfy({ $0.isValid && $0.layers.count <= 8 && $0.name.utf8.count <= 256 }),
              poses.allSatisfy({ $0.invertible && $0.position.length < 100_000 && $0.scale.length < 10_000 })
        else { throw SceneError.invalidDocument }
        var nodes = [Node]()
        for (i, item) in instances.enumerated() {
            guard shapes.indices.contains(item.geometry), paint.indices.contains(item.material),
                  item.poses.allSatisfy(poses.indices.contains)
            else { throw SceneError.invalidDocument }
            budget -= costs[item.geometry]
            guard budget >= 0 else { throw SceneError.budgetExceeded }
            var node = Node("context\(i)", name: item.path, geometry: shapes[item.geometry], material: paint[item.material])
            for (layer, pose) in item.poses.reversed().enumerated() {
                if layer > 0 {
                    let child = node
                    node = Node("context\(i)") { child }
                }
                node.transform = poses[pose]
            }
            nodes.append(node)
        }
        return nodes
    }
}

extension StudioDocument.Site {
    func transformField(tool: TransformTool, axis: Int) -> StudioDocument.Field? {
        let key: String
        switch tool {
        case .move: key = ["x", "y", "z"][axis]
        case .rotate: key = ["rotationX", "rotationY", "rotationZ"][axis]
        case .scale: key = self["scale"] == nil ? ["scaleX", "scaleY", "scaleZ"][axis] : "scale"
        }
        return fields.first { $0.name == key }
    }

    fileprivate func previewNode(id: String, original: Material?) throws -> Node {
        func value(_ key: String, _ fallback: Float = 0) -> Float {
            self[key].map { Float($0) } ?? fallback
        }
        let geometry: Geometry
        switch shape {
        case "vase":
            geometry = .vase(Vase(height: value("height", 0.38), base: value("base", 0.078),
                                  neck: value("neck", 0.044), bulge: value("bulge", 0.048),
                                  wall: value("wall", 0.005), segments: Int(value("segments", 48))))
        case "box":
            geometry = .box(size: [value("width", 1), value("height", 1), value("depth", 1)],
                            bevel: value("bevel"), steps: Int(value("steps", 3)))
        case "sphere":
            geometry = .sphere(radius: value("radius", 0.5), segments: Int(value("segments", 32)),
                               rings: Int(value("rings", 16)))
        case "cylinder":
            geometry = .cylinder(radius: value("radius", 0.5), height: value("height", 1),
                                 segments: Int(value("segments", 48)))
        case "torus":
            geometry = .torus(radius: value("radius", 0.5), tube: value("tube", 0.1),
                              segments: Int(value("segments", 48)), sides: Int(value("sides", 12)))
        default: throw SceneError.invalidField("shape")
        }
        var surface: Material = switch material {
        case "oak": .oak
        case "steel": .steel
        case "porcelain": .porcelain
        case "brass": .brass
        case "walnut": .walnut
        default: shape == "vase" ? .porcelain : .clay
        }
        if let original {
            surface = original
        } else if let sample = self.surface, sample.color.count == 3 {
            surface = Material(name, [Float(sample.color[0]), Float(sample.color[1]), Float(sample.color[2])],
                               metallic: Float(sample.metallic), roughness: Float(sample.roughness),
                               pattern: Material.Pattern(rawValue: sample.pattern) ?? .solid,
                               frequency: Float(sample.frequency))
        }
        surface.base.color = [value("red", surface.base.color.x), value("green", surface.base.color.y),
                              value("blue", surface.base.color.z)]
        surface.base.metallic = value("metallic", surface.base.metallic)
        surface.base.roughness = value("roughness", surface.base.roughness)
        var node = Node(id, name: name, geometry: geometry, material: surface)
            .positioned([value("x"), value("y"), value("z")])
            .scaled([value("scaleX", 1), value("scaleY", 1), value("scaleZ", 1)])
            .scaled(value("scale", 1))
        for key in rotationOrder {
            let axis: Vector3 = key == "rotationX" ? [1, 0, 0] : key == "rotationY" ? [0, 1, 0] : [0, 0, 1]
            node = node.rotated(value(key), around: axis)
        }
        return node
    }
}
#endif
