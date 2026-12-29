import Destruction
import Foundation
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerExamples
import ShakerGeometry
import ShakerLive
import ShakerMaterials
import ShakerOffline
import ShakerRendering
import ShakerScene

public enum Template: String, Sendable, CaseIterable {
    case blank, vase, countertop, livingRoom, watch, watchFilm, impacts, atelier

    public func document() -> Document {
        switch self {
        case .atelier: return Document(Catalog.studio())
        case .impacts: return Document(Impacts.scene())
        case .watchFilm: return Document(PocketWatch.scene(), animation: PocketWatch.film())
        case .watch: return Document(PocketWatch.scene(), animation: PocketWatch.clip())
        case .livingRoom: return Document(LivingRoom.scene())
        case .blank: return Document(Scene("Untitled") {})
        case .vase:
            let scene = Scene(
                "Vase", camera: Camera(eye: [0.43, 0.39, 0.69], target: [0, 0.19, 0], verticalFOV: 0.62)
            ) {
                Vase().material(.porcelain)
                Node("key", light: Light(.sun, color: [1, 0.88, 0.75], intensity: 3.2))
                    .rotated(0.93, around: [1, 0.6, 0.8])
                Node("rim", light: Light(.point, color: [0.64, 0.81, 1], intensity: 0.58, radius: 0.08))
                    .positioned([0.25, 0.4, -0.44])
            }
            return Document(scene, sources: ["Radius.swift": LiveVase.defaultSource])
        case .countertop:
            var scene = Countertop.scene()
            scene.camera = Countertop.camera(tick: 0)
            return Document(scene, sources: ["Radius.swift": LiveVase.defaultSource])
        }
    }
}

public struct Inspection: Encodable, Sendable {
    public struct Item: Encodable, Sendable {
        public var path: String
        public var name: String
        public var hidden: Bool
        public var transform: Transform
        public var material: String?
        public var properties: [Field]
        public var systems: [String]
        public var asset: AssetReference?
        public var localMesh: MeshReport?
        public var worldBounds: Bounds?
    }
    public var scene: String
    public var camera: Camera
    public var inputs: [Field]?
    public var visibleMeshes: Int
    public var triangles: Int
    public var items: [Item]

    public init(_ scene: Scene, path: String? = nil, geometry: Bool = false) throws {
        let frame = try Frame(scene)
        let objects = Dictionary(uniqueKeysWithValues: frame.objects.map { ($0.path, $0) })
        var items: [Item] = []
        var reports: [MeshKey: MeshReport] = [:]
        try scene.visit { id, node in
            guard path == nil || path == id else { return }
            var bounds: Bounds?
            var report: MeshReport?
            if let obj = objects[id] {
                var b = Bounds(obj.basis.point(obj.mesh.vertices[0].position))
                for vertex in obj.mesh.vertices { b.include(obj.basis.point(vertex.position)) }
                bounds = b
                if geometry {
                    let r = reports[obj.key] ?? obj.mesh.inspect()
                    reports[obj.key] = r
                    report = r
                }
            } else if geometry {
                report = try node.mesh()?.inspect()
            }
            items.append(
                Item(
                    path: id, name: node.name, hidden: node.hidden, transform: node.transform,
                    material: node.geometry == nil ? nil : node.material.name,
                    properties: node.properties, systems: node.components.map { $0.type },
                    asset: node.asset, localMesh: report, worldBounds: bounds))
        }
        if let path, items.isEmpty { throw SceneError.missingNode(path) }
        self.scene = scene.name
        inputs = scene.inputs
        camera = scene.camera
        visibleMeshes = frame.objects.count
        triangles = frame.triangleCount
        self.items = items
    }
}

public struct Simulation: Sendable {
    public struct Contact: Encodable, Sendable {
        public var tick: Int
        public var body: String
        public var surface: String
        public var joules: Float
        public var point: Vector3
    }
    public var scene: Scene
    public var events: [Contact]
    public init(_ scene: Scene, steps: Int, push: String? = nil, impulse: Vector3 = [1.25, 0, 0]) throws {
        guard (0...72_000).contains(steps), impulse.finite else { throw SceneError.invalidField("simulation") }
        var world = try PhysicsWorld(scene, systems: [FractureSystem()])
        if let push { try world.applyImpulse(impulse, to: push) }
        var events: [Contact] = []
        for _ in 0..<steps {
            try Task.checkCancellation()
            try world.step()
            for hit in world.impacts {
                guard events.count < 100_000 else { throw SceneError.budgetExceeded }
                events.append(
                    Contact(
                        tick: world.tick, body: hit.body, surface: hit.surface, joules: hit.energy,
                        point: hit.point))
            }
        }
        self.scene = world.scene
        self.events = events
    }
}

public struct Preview: Sendable {
    private let renderer: Renderer
    public let camera: Camera
    public init(
        _ scene: Scene, focus: String? = nil, isolate: Bool = false, options: RenderOptions = RenderOptions()
    ) throws {
        var frame = try Frame(scene)
        if isolate {
            guard let focus else { throw SceneError.invalidField("focus") }
            frame.objects.removeAll { $0.path != focus && !$0.path.hasPrefix(focus + "/") }
        }
        renderer = try Renderer(frame, options: options)
        if let focus {
            guard
                let focused = frame.focus(
                    focus, from: scene.camera, aspect: Float(options.width) / Float(options.height))
            else {
                throw SceneError.missingNode(focus)
            }
            camera = focused
        } else {
            camera = scene.camera
        }
    }
    public func render(angle: Float = 0) async throws -> Image {
        guard angle.isFinite else { throw SceneError.invalidField("angle") }
        var view = camera
        let q = Quaternion(axis: [0, 1, 0], radians: angle)
        view.eye = camera.target + q.rotate(camera.eye - camera.target)
        view.up = q.rotate(camera.up)
        return try await renderer.render(camera: view)
    }
}
