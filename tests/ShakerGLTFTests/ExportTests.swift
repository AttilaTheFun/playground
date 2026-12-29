import Foundation
import ShakerAnimation
import ShakerExamples
import ShakerGLTF
import ShakerGeometry
import ShakerScene
import Testing

private func word(_ file: Data, _ offset: Int) -> Int {
    Int(UInt32(littleEndian: file.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }))
}

@Test func binaryLayout() throws {
    let scene = Countertop.scene()
    let file = try GLTF.binary(scene)
    #expect(file.starts(with: "glTF".utf8))
    #expect(word(file, 4) == 2)
    #expect(word(file, 8) == file.count)
    let bin = 20 + word(file, 12)
    #expect(bin % 4 == 0)
    #expect(word(file, 16) == 0x4e4f_534a)
    #expect(word(file, bin) + bin + 8 == file.count)
    #expect(word(file, bin + 4) == 0x004e_4942)
    #expect(try GLTF.binary(scene) == file)
}

private struct Manifest: Decodable {
    struct Item: Decodable {
        let translation: [Float]?
        let extras: [String: String]?
        let matrix: [Float]?
        let children: [Int]?
        let mesh: Int?
        let scale: [Float]?
    }
    struct Accessor: Decodable {
        let bufferView: Int
        let count: Int
        let type: String
    }
    struct Animation: Decodable {
        struct Sampler: Decodable {
            let input: Int
            let output: Int
            let interpolation: String
        }
        struct Channel: Decodable {
            struct Target: Decodable {
                let node: Int
                let path: String
            }
            let target: Target
            let sampler: Int
        }
        let channels: [Channel]
        let samplers: [Sampler]
    }
    struct Mesh: Decodable {
        struct Primitive: Decodable {
            let material: Int
            let attributes: [String: Int]
        }
        let primitives: [Primitive]
    }
    struct Paint: Decodable {
        struct PBR: Decodable { let baseColorFactor: [Float] }
        let pbrMetallicRoughness: PBR
    }
    let meshes: [Mesh]?
    let materials: [Paint]?
    let nodes: [Item]
    let animations: [Animation]?
    let bufferViews: [[String: Int]]
    let accessors: [Accessor]
}

private func manifest(_ data: Data) throws -> Manifest {
    try JSONDecoder().decode(Manifest.self, from: data.subdata(in: 20..<(20 + word(data, 12))))
}

@Test func hierarchyAndCamera() throws {
    var hidden = Vase().node
    hidden.hidden = true
    let shape = Node("first", geometry: .box(size: [2, 1, 3])).steel()
    var other = shape.scaled([-1, 2, 3])
    other.id = "second"
    let scene = Scene("Instances") {
        Node("root") {
            shape
            other
            hidden
        }.positioned([1, 2, 3])
    }
    let m = try manifest(GLTF.binary(scene))
    #expect(m.nodes.count == 4)
    #expect(m.nodes[0].children == [1, 2])
    #expect(m.nodes[0].translation == [1, 2, 3])
    #expect(m.nodes[1].mesh == m.nodes[2].mesh)
    #expect(m.nodes[1].mesh == 0)
    #expect(m.nodes[2].scale == [-1, 2, 3])
    #expect(m.nodes[2].extras?["shakerPath"] == "root/second")
    let camera = try #require(m.nodes[3].matrix)
    #expect(camera[12] == scene.camera.eye.x)
    #expect(camera[10] == -scene.camera.forward.z)
    #expect(try manifest(GLTF.binary(scene, includeCamera: false)).nodes.count == 3)
}

@Test func preservesWholeTurns() throws {
    let scene = Scene("Spin") { Vase() }
    let track = Track("vase", .rotation(axis: [0, 1, 0]), [Keyframe(0, 0), Keyframe(2, 4 * Float.pi)])
    let clip = Clip("Twice", duration: 2, tracks: [track])
    let file = try GLTF.binary(scene, animation: clip)
    let m = try manifest(file)
    let sampler = try #require(m.animations?.first?.samplers.first)
    #expect(sampler.interpolation == "LINEAR")
    let output = m.accessors[sampler.output]
    #expect(output.count == 9)
    #expect(output.type == "VEC4")
    let offset = try #require(m.bufferViews[output.bufferView]["byteOffset"])
    let base = 28 + word(file, 12) + offset
    let q = (0..<output.count).map { i in
        (0..<4).map { j in Float(bitPattern: UInt32(word(file, base + 16 * i + 4 * j))) }
    }
    #expect(abs(q[2][1] - 1) < 0.0001)
    #expect(abs(q[4][3] + 1) < 0.0001)
    #expect(abs(q[8][3] - 1) < 0.0001)
}

@Test func parameterAnimationNeedsExplicitPose() throws {
    let scene = Scene("Vase") { Vase() }
    let track = Track("vase", .property("geometry.height"), [Keyframe(0, 0.3), Keyframe(1, 0.5)])
    let clip = Clip("Grow", duration: 1, tracks: [track])
    #expect(throws: GLTFError.unsupportedTrack("vase/geometry.height")) {
        try GLTF.binary(scene, animation: clip)
    }
    let pose = try clip.pose(scene, at: 0.5)
    #expect(try GLTF.binary(pose) != GLTF.binary(scene))
}

@Test func fiveBeatsPerSecond() throws {
    let scene = PocketWatch.scene()
    let clip = PocketWatch.clip()
    try clip.validate(for: scene)
    let animation = try #require(try manifest(GLTF.binary(scene, animation: clip)).animations?.first)
    #expect(animation.samplers.count == clip.tracks.count)
    let gears = ["Barrel", "Third", "Fourth", "Transfer", "Escape", "Center", "Pinion"]
    func wheel(_ name: String) throws -> (Vector3, SpurGear) {
        let node = try #require(scene.node(at: "watch/movement/" + name))
        guard case .spurGear(let g) = node.children.first?.geometry else { throw SceneError.missingNode(name) }
        return (node.transform.position, g)
    }
    func angle(_ name: String, _ time: Float) throws -> Float {
        let track = try #require(clip.tracks.first { $0.path == "watch/" + name })
        return try track.sample(at: time)
    }
    for i in [0, 1, 2, 3, 5] {
        let (a, x) = try wheel(gears[i])
        let (b, y) = try wheel(gears[i + 1])
        #expect(abs((a - b).length - x.pitchRadius - y.pitchRadius) < 0.00001)
        #expect(x.module == y.module)
        for t: Float in [0.182, 1.1, 5.573, 12] {
            let u = try angle("movement/" + gears[i], t) * Float(x.teeth)
            let v = try angle("movement/" + gears[i + 1], t) * Float(y.teeth)
            #expect(abs(u + v) < 0.0001)
        }
    }
    let (a, _) = try wheel("Third")
    let (b, _) = try wheel("Pinion")
    #expect(Vector3(a.x - b.x, a.y - b.y, 0).length < 0.00001)
    #expect(try angle("movement/Pinion", 2.75) == angle("movement/Third", 2.75))
    #expect(try angle("movement/Center", 5) == angle("hands/second", 5))
    #expect(try angle("hands/second", 0.15) == 0)
    #expect(try abs(angle("hands/second", 1) + .pi / 30) < 0.00001)
    #expect(try abs(angle("hands/second", 12) + 0.4 * .pi) < 0.00001)
    #expect(try clip.pose(scene, at: 1.33) != scene)
    #expect(try clip.pose(scene, at: 0) == scene)
}

@Test func animatedCamera() throws {
    let scene = Scene("Tripod") { Vase() }
    var end = scene.camera
    end.eye = [-2, 1, 7]
    let track = CameraTrack([CameraKey(0, scene.camera), CameraKey(1, end)])
    let clip = Clip("Orbit", duration: 1, tracks: [], camera: track)
    let m = try manifest(GLTF.binary(scene, animation: clip))
    #expect(m.nodes.last?.matrix == nil)
    let animation = try #require(m.animations?.first)
    #expect(animation.samplers.count == 2)
    #expect(m.accessors[animation.samplers[0].input].count == 61)
    #expect(m.accessors[animation.samplers[1].output].type == "VEC4")
    var zoom = clip
    zoom.camera?.keys[1].camera.verticalFOV = 0.47
    #expect(throws: GLTFError.unsupportedTrack("camera.verticalFOV")) { try GLTF.binary(scene, animation: zoom) }
    let omitted = try manifest(GLTF.binary(scene, animation: zoom, includeCamera: false))
    #expect(omitted.animations == nil)
}

@Test func sharedPaintRetainsTintAndFullVertexColor() throws {
    let a = Node("a", geometry: .box(size: [1, 2, 3])).oak()
    let b = Node("b", geometry: .box(size: [5, 4, 1])).oak()
    let file = try GLTF.binary(
        Scene("Grain") {
            a
            b
        })
    let m = try manifest(file)
    let paints = try #require(m.materials)
    #expect(paints.count == 1)
    let rgb = paints[0].pbrMetallicRoughness.baseColorFactor
    #expect(rgb[0] > rgb[1] && rgb[1] > rgb[2])
    for (index, node) in [a, b].enumerated() {
        let primitive = try #require(m.meshes?[index].primitives.first)
        #expect(primitive.material == 0)
        let attribute = try #require(primitive.attributes["COLOR_0"])
        let accessor = m.accessors[attribute]
        let offset = try #require(m.bufferViews[accessor.bufferView]["byteOffset"])
        let start = 28 + word(file, 12) + offset
        let mesh = try #require(try node.mesh())
        for (i, v) in mesh.vertices.enumerated() {
            let sample = node.material.sample(at: v.position, normal: v.normal)
            for c in 0..<3 {
                let value = Float(bitPattern: UInt32(word(file, start + i * 12 + c * 4)))
                #expect((0...1).contains(value))
                #expect(abs(value * rgb[c] - sample.color[c]) < 0.000001)
            }
        }
    }
}

@Test func bakedMotionUsesSteppedLifetimesAndContinuousMovement() throws {
    let prop = Node("prop", geometry: .box(size: [1, 1, 1]))
    let crack = Node("crack", geometry: .sphere(radius: 0.03))
    let shard = Node("piece", geometry: .box(size: [1, 0.2, 1]))
    var tick = 0
    let data = try GLTF.baked(Scene("Take") { prop }, steps: 4, rate: 2) {
        tick += 1
        if tick == 1 {
            var changed = prop
            changed.children = [crack]
            return Scene("Take") { changed }
        }
        return Scene("Take") {
            shard.positioned([Float(tick), 0, 0]).rotated(Float(tick) * 0.4, around: [0, 1, 0])
        }
    }
    let m = try manifest(data)
    let animation = try #require(m.animations?.first)
    #expect(tick == 4)
    #expect(m.nodes[1].extras?["shakerPath"] == "prop/crack")
    #expect(m.nodes[1].scale == [0, 0, 0])
    #expect(m.nodes[2].scale == [0, 0, 0])
    func values(_ index: Int, _ width: Int) throws -> [Float] {
        let stream = m.accessors[index]
        let offset = try #require(m.bufferViews[stream.bufferView]["byteOffset"])
        return (0..<(stream.count * width)).map {
            Float(bitPattern: UInt32(word(data, 28 + word(data, 12) + offset + 4 * $0)))
        }
    }
    #expect(animation.channels.count == 5)
    for channel in animation.channels {
        let sampler = animation.samplers[channel.sampler]
        let times = try values(sampler.input, 1)
        if channel.target.path == "scale" {
            #expect(sampler.interpolation == "STEP")
            let x = try values(sampler.output, 3).enumerated().compactMap { $0.offset % 3 == 0 ? $0.element : nil }
            switch channel.target.node {
            case 0:
                #expect(times == [0, 1, 2])
                #expect(x == [1, 0, 0])
            case 1:
                #expect(times == [0, 0.5, 1, 2])
                #expect(x == [0, 1, 0, 0])
            default:
                #expect(times == [0, 1, 2])
                #expect(x == [0, 1, 1])
            }
        } else {
            #expect(times == [1, 1.5, 2])
            #expect(sampler.interpolation == "LINEAR")
            if channel.target.path == "translation" {
                #expect(try values(sampler.output, 3) == [2, 0, 0, 3, 0, 0, 4, 0, 0])
            }
        }
    }
}

@Test func bakeRejectsReusedPathsAndChangingGeometry() throws {
    let start = Scene("Take") { Vase() }
    var tick = 0
    #expect(throws: GLTFError.unsupportedTrack("vase")) {
        try GLTF.baked(start, steps: 2) {
            tick += 1
            return tick == 1 ? Scene("Gap") {} : start
        }
    }
    #expect(throws: GLTFError.unsupportedTrack("vase")) {
        try GLTF.baked(start, steps: 1) { Scene("Take") { Vase(height: 1) } }
    }
    #expect(throws: GLTFError.unsupportedTrack("no motion")) {
        try GLTF.baked(start, steps: 1) { start }
    }
}

@Test func recordingRejectsTruncationAndAbortsOnBadFrame() throws {
    let scene = Scene("Take") { Vase() }
    var take = try GLTF.Recording(scene, steps: 1)
    #expect(throws: SceneError.invalidDocument) { try take.binary() }
    var broken = scene
    broken.roots[0].transform.scale = .zero
    #expect(throws: SceneError.self) { try take.append(broken) }
    #expect(throws: SceneError.invalidDocument) { try take.append(scene) }
    #expect(throws: SceneError.invalidDocument) { try take.binary() }
}
