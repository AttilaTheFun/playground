import Foundation
import ShakerAnimation
import ShakerGeometry
import ShakerMaterials
import ShakerRendering
import ShakerScene

/// Export the visible hierarchy, preserving local transforms and stable authoring paths.
/// For a simulated or parameter-animated frame, pass the evaluated scene without a clip.
public enum GLTF {
    public static func binary(_ scene: Scene, animation: Clip? = nil, includeCamera: Bool = true) throws -> Data {
        try encode(scene, animation: animation, includeCamera: includeCamera, motion: nil)
    }

    static func encode(_ scene: Scene, animation: Clip?, includeCamera: Bool, motion: Motion?) throws -> Data {
        let frame = try Frame(scene)
        if let animation { try animation.validate(for: scene) }
        var writer = Writer()
        try writer.measureColors(frame.objects)
        let instances = Dictionary(uniqueKeysWithValues: frame.objects.map { ($0.path, $0) })
        var roots = try writer.visit(scene.roots, prefix: "", instances: instances)
        var animatedCamera: Int?
        var cameras: [CameraRecord] = []
        if includeCamera {
            roots.append(writer.nodes.count)
            let c = try animation?.camera?.sample(at: 0) ?? scene.camera
            if let track = animation?.camera {
                guard track.keys.allSatisfy({ $0.camera.verticalFOV == c.verticalFOV }) else {
                    throw GLTFError.unsupportedTrack("camera.verticalFOV")
                }
                animatedCamera = writer.nodes.count
                writer.nodes.append(
                    ObjectRecord(
                        name: "Camera", translation: c.eye.triple, rotation: c.orientation.xyzw, camera: 0))
            } else {
                let matrix =
                    c.right.triple + [0] + c.vertical.triple + [0] + (-c.forward).triple + [0] + c.eye.triple + [1]
                writer.nodes.append(ObjectRecord(name: "Camera", matrix: matrix, camera: 0))
            }
            cameras.append(CameraRecord(perspective: ["yfov": c.verticalFOV, "znear": 0.001]))
        }
        guard !roots.isEmpty else { throw SceneError.invalidDocument }
        var result = Root(
            scenes: [SceneRecord(name: scene.name, nodes: roots)], nodes: writer.nodes,
            cameras: cameras.isEmpty ? nil : cameras)
        if !writer.lights.isEmpty {
            result.extensionsUsed = [lightsKey]
            result.extensions = [lightsKey: ["lights": writer.lights]]
        }
        if let animation, !animation.tracks.isEmpty || animatedCamera != nil {
            var record = try writer.animation(animation, scene: scene)
            if let index = animatedCamera, let track = animation.camera {
                try writer.addCamera(track, duration: animation.duration, index: index, to: &record)
            }
            result.animations = [record]
        }
        if let motion {
            result.animations = [try writer.animation(motion)]
            result.nodes = writer.nodes
        }
        if !writer.meshes.isEmpty {
            result.meshes = writer.meshes
            result.materials = writer.materials
        }
        if !writer.binary.bytes.isEmpty {
            result.accessors = writer.binary.accessors
            result.bufferViews = writer.binary.views
            result.buffers = [["byteLength": writer.binary.bytes.count]]
        }
        return try writer.binary.wrapped(result)
    }
}

private let lightsKey = "KHR_lights_punctual"

struct Writer {
    var binary = Binary()
    var nodes: [ObjectRecord] = []
    var paths: [String: Int] = [:]
    var lights: [LightRecord] = []
    var meshes: [MeshRecord] = []
    var materials: [MaterialRecord] = []
    private var primitives: [MeshKey: Primitive] = [:]
    private var painted: [MeshKey: [Material: Int]] = [:]
    private var paints: [Material: Int] = [:]
    private var peaks: [Material: Vector3] = [:]

    // glTF multiplies vertex colors by the material factor. Keep the hue
    // visible even in readers that only support material factors. A material
    // can span many meshes, so measure each distinct paint/shape pair once.
    mutating func measureColors(_ objects: [Instance]) throws {
        var seen: [MeshKey: Set<Material>] = [:]
        for object in objects {
            let paint = object.material
            guard paint.pattern != .solid || !paint.layers.isEmpty,
                seen[object.key, default: []].insert(paint).inserted
            else { continue }
            var peak = peaks[paint] ?? .zero
            for vertex in object.mesh.vertices {
                let color = paint.sample(at: vertex.position, normal: vertex.normal).color
                guard color.finite else { throw SceneError.invalidNode(object.path) }
                let rgb = color.unitRange
                peak = Vector3(max(peak.x, rgb.x), max(peak.y, rgb.y), max(peak.z, rgb.z))
            }
            peaks[paint] = peak
        }
    }

    mutating func visit(_ group: [Node], prefix: String, instances: [String: Instance]) throws -> [Int] {
        var result: [Int] = []
        for node in group where !node.hidden {
            let path = prefix + node.id
            let index = nodes.count
            paths[path] = index
            result.append(index)
            let t = node.transform
            var record = ObjectRecord(
                name: node.name, translation: t.position.triple,
                rotation: t.rotation.normalized.xyzw, scale: t.scale.triple,
                extras: ["shakerPath": path])
            if let instance = instances[path] { record.mesh = try mesh(instance) }
            nodes.append(record)
            var children = try visit(node.children, prefix: path + "/", instances: instances)
            if let lamp = node.light {
                guard (0..<3).allSatisfy({ lamp.color[$0] >= 0 }) else { throw GLTFError.invalidLight(path) }
                let peak = max(1, lamp.color.x, lamp.color.y, lamp.color.z)
                // Shaker's local +Y points towards the sun. glTF emits along -Z.
                children.append(nodes.count)
                nodes.append(
                    ObjectRecord(
                        name: node.name + " light",
                        rotation: Quaternion(axis: [1, 0, 0], radians: -.pi / 2).xyzw,
                        extensions: [lightsKey: ["light": lights.count]]))
                lights.append(
                    LightRecord(
                        type: lamp.kind == .sun ? "directional" : "point",
                        color: (lamp.color / peak).triple, intensity: peak * lamp.intensity))
            }
            if !children.isEmpty { nodes[index].children = children }
        }
        return result
    }

    private mutating func mesh(_ object: Instance) throws -> Int {
        let paint = object.material
        if let old = painted[object.key]?[paint] { return old }
        let shape = object.mesh
        var primitive: Primitive
        if let saved = primitives[object.key] {
            primitive = saved
        } else {
            let count = shape.vertices.count
            guard count <= 2_000_000, shape.indices.count <= 6_000_000 else { throw GLTFError.sizeLimit }
            let bounds = shape.bounds
            let positions = try binary.stream(
                "VEC3", count: count, target: 34962,
                min: bounds.minimum.triple, max: bounds.maximum.triple
            ) { data in
                for v in shape.vertices { data.vector(v.position) }
            }
            let normals = try binary.stream("VEC3", count: count, target: 34962) { data in
                for v in shape.vertices { data.vector(v.normal.normalized()) }
            }
            let uv = try binary.stream("VEC2", count: count, target: 34962) { data in
                for v in shape.vertices {
                    data.word(v.uv.x.bitPattern)
                    data.word(v.uv.y.bitPattern)
                }
            }
            let indices = try binary.stream("SCALAR", count: shape.indices.count, target: 34963) { data in
                for i in shape.indices { data.word(i) }
            }
            primitive = Primitive(
                attributes: ["POSITION": positions, "NORMAL": normals, "TEXCOORD_0": uv], indices: indices)
            primitives[object.key] = primitive
        }

        if let peak = peaks[paint] {
            var divisor = peak
            for i in 0..<3 where divisor[i] == 0 { divisor[i] = 1 }
            let scale = divisor
            primitive.attributes["COLOR_0"] = try binary.stream("VEC3", count: shape.vertices.count, target: 34962)
            { data in
                for v in shape.vertices {
                    let sample = paint.sample(at: v.position, normal: v.normal)
                    data.vector(sample.color.unitRange / scale)
                }
            }
        }
        if let saved = paints[paint] {
            primitive.material = saved
        } else {
            let s = paint.sample(at: .zero, normal: [0, 1, 0])
            let rgb = peaks[paint] ?? s.color.unitRange
            let pbr = PBR(
                baseColorFactor: rgb.triple + [s.opacity], metallicFactor: s.metallic, roughnessFactor: s.roughness
            )
            primitive.material = materials.count
            paints[paint] = materials.count
            materials.append(
                MaterialRecord(
                    name: paint.name, pbrMetallicRoughness: pbr,
                    emissiveFactor: s.emission.unitRange.triple, alphaMode: s.opacity < 1 ? "BLEND" : "OPAQUE"))
        }
        let index = meshes.count
        painted[object.key, default: [:]][paint] = index
        meshes.append(MeshRecord(primitives: [primitive]))
        return index
    }
}

extension Data {
    mutating func vector(_ v: Vector3) {
        word(v.x.bitPattern)
        word(v.y.bitPattern)
        word(v.z.bitPattern)
    }
}

extension Vector3 {
    fileprivate var unitRange: Vector3 {
        Vector3(Swift.min(1, Swift.max(0, x)), Swift.min(1, Swift.max(0, y)), Swift.min(1, Swift.max(0, z)))
    }
}
