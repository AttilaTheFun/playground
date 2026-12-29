import Foundation
import Physics
import ShakerExamples
import ShakerGeometry
import ShakerMaterials
import ShakerOffline
import ShakerRendering
import ShakerScene
import Testing

private func stage() -> Scene {
    Scene("Test", camera: Camera(eye: [0, 0, 5], target: .zero)) {
        Node("far", geometry: .box(size: .one))
        Node("group") {
            Node("near", geometry: .box(size: .one)).oak()
        }.positioned([0, 0, 2])
        Node("light", light: Light(.point)).positioned([1, 1.7, 4])
    }
}

@Test func pickingAndProjection() throws {
    var cache = MeshCache()
    let frame = try Frame(stage(), cache: &cache)
    #expect(cache.count == 1)
    #expect(frame.triangleCount == 24)
    let camera = frame.camera
    let uv = try #require(camera.project([0.32, 0.24, 2.5], aspect: 2))
    let ray = camera.ray(at: uv, aspect: 2)
    let index = try RayIndex(frame)
    let hit = try #require(index.firstHit(ray))
    #expect(frame.objects[hit.index].path == "group/near")
    #expect((hit.local - [0.32, 0.24, 0.5]).length < 1e-5)
    #expect(dot(hit.normal, ray.direction) < 0)
    #expect(!index.obstructed(ray, distance: hit.distance - 0.01))
    #expect(index.obstructed(ray, distance: hit.distance + 0.01))
    #expect(camera.project([0, 0, 10], aspect: 1) == nil)
    #expect(!index.obstructed(camera.ray(at: [1, 0], aspect: 1)))
    _ = try Frame(Scene("Empty") {}, cache: &cache)
    #expect(cache.count == 0)
}

@Test func inheritedScaleAndShear() {
    let b = Basis().appending(Transform(position: [3, 2, 1], scale: [2, -3, 1]))
        .appending(Transform(rotation: Quaternion(axis: [1, 0, 0], radians: 1.25)))
    let p: Vector3 = [1, 2, 3]
    #expect((p - b.localPoint(b.point(p))).length < 1e-5)
    #expect(abs(dot(b.normal([0, 0, 1]), b.direction([0, 1, 0]))) < 1e-5)
    #expect(b.determinant < 0)
}

@Test func offlineWorkersAgree() async throws {
    let frame = try Frame(stage())
    var settings = RenderOptions(width: 43, height: 31, samples: 3, bounces: 1, workers: 1)
    let one = try await Renderer(frame, options: settings).render()
    settings.workers = 3
    let many = try await Renderer(frame, options: settings).render()
    #expect(one == many)
    #expect(one.rgb.count == 43 * 31 * 3)
    #expect(Set(one.rgb).count > 30)
    #expect(Array(one.png().prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
    settings.width = 0
    #expect(throws: MeshError.self) { try Renderer(frame, options: settings) }
}

@Test func fallInFrame() throws {
    var world = try Countertop.preview()
    for t in 0...200 {
        if t > 0 { try world.step() }
        if t % 10 != 0 { continue }
        let camera = Countertop.camera(tick: t)
        for node in world.scene.roots where node.component(RigidBody.type) != nil {
            let mesh = try #require(try node.mesh())
            let center = node.transform.point(mesh.bounds.center)
            let uv = try #require(camera.project(center, aspect: 16.0 / 9))
            #expect(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1)
        }
    }
    #expect(world.scene.node(at: "vase") == nil)
}

@Test func navigationAndHandles() throws {
    let frame = try Frame(stage())
    let c = frame.camera
    #expect(abs((c.orbit([1, -20]).eye - c.target).length - 5) < 0.0001)
    #expect(c.orbit([1, 20]).isValid)
    #expect((c.pan([1, 0]).forward - c.forward).length < 0.0001)
    #expect(c.dolly(0.5).eye.z == 2.5)
    let near = try #require(frame.focus("group", from: c, aspect: 2))
    #expect(near.target == [0, 0, 2])
    let parent = Basis().appending(Transform(scale: [2, 1, 1]))
    let handle = try #require(
        Handle(axis: 0, tool: .move, node: .identity, parent: parent, camera: c, viewport: [800, 600]))
    let moved = handle.applying([100, 0])
    let uv = try #require(c.project(parent.point(moved.position), aspect: 4.0 / 3))
    #expect(abs(uv.x * 800 - 500) < 0.01)
    let scale = try #require(
        Handle(axis: 1, tool: .scale, node: .identity, parent: parent, camera: c, viewport: [800, 600]))
    #expect(scale.applying([0, 10000]).scale.y > 0)
}

@Test func thinLensAndPinhole() async throws {
    let frame = try Frame(stage())
    var settings = RenderOptions(width: 48, height: 40, samples: 12, bounces: 0, workers: 1)
    let renderer = try Renderer(frame, options: settings)
    let sharp = try await renderer.render()
    var camera = frame.camera
    camera.apertureRadius = 0
    #expect(try await renderer.render(camera: camera) == sharp)
    camera.apertureRadius = 0.19
    let defocused = try await renderer.render(camera: camera)
    #expect(defocused != sharp)
    camera.focusDistance = 2.5
    let focused = try await renderer.render(camera: camera)
    #expect(focused != defocused)
    settings.workers = 3
    #expect(try await Renderer(frame, options: settings).render(camera: camera) == focused)
    camera.focusDistance = 0
    #expect(!camera.isValid)
    camera.focusDistance = nil
    camera.apertureRadius = -.infinity
    #expect(!camera.isValid)
}

@Test func sunlightCoversTransformedGeometry() throws {
    #expect(try SunProjection(Frame(stage())) == nil)
    var scene = stage()
    scene.roots.append(Node("sun", light: Light(.sun)))
    scene.roots.append(
        Node("slope") {
            Node("box", geometry: .box(size: [4, 1, 5])).rotated(0.73).positioned([-5, 1, 4])
        }.scaled([-1.2, 1, 0.7]).rotated(0.24))
    let frame = try Frame(scene)
    let sun = try #require(SunProjection(frame))
    #expect(sun.lightIndex == 1)
    #expect(sun.project([0, 1, 0]).z > sun.project(.zero).z)
    for object in frame.objects {
        for v in object.mesh.vertices {
            let q = sun.project(object.basis.point(v.position))
            #expect(abs(q.x) < 1 && abs(q.y) < 1 && q.z > 0 && q.z < 1)
        }
    }
}

private func hdrHeader(_ w: Int, _ h: Int) -> Data {
    Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
}

@Test func hdrScanlinesPreserveEnergyAndRejectCorruption() throws {
    var literal = hdrHeader(2, 1)
    literal.append(contentsOf: [128, 64, 32, 130, 128, 64, 32, 130])
    var encoded = hdrHeader(8, 4)
    for _ in 0..<4 { encoded.append(contentsOf: [2, 2, 0, 8, 136, 128, 136, 64, 136, 32, 136, 130]) }
    let light = try EnvironmentMap(hdr: encoded)
    #expect(light == (try EnvironmentMap(hdr: literal)))
    let probe = try LightProbe(light)
    for n: Vector3 in [[0, 1, 0], [0, 0, -1], [1, 0, 0]] {
        #expect((probe.diffuse(n) - Vector3(2, 1, 0.5)).length < 0.0001)
        #expect((probe.radiance(n, roughness: 0.78) - Vector3(2, 1, 0.5)).length < 0.0001)
    }
    for suffix: [UInt8] in [[], [2, 2, 0, 8, 0], [2, 2, 0, 8, 137, 128], [2, 2, 0, 9], [2, 2, 0, 8, 2, 1]] {
        let bad = hdrHeader(8, 4) + Data(suffix)
        #expect(throws: SceneError.self) { try EnvironmentMap(hdr: bad) }
    }
    #expect(throws: SceneError.self) { try EnvironmentMap(hdr: hdrHeader(1, 4097)) }
    #expect(throws: SceneError.self) { try EnvironmentMap(hdr: encoded.dropLast()) }
    #expect(throws: SceneError.self) { try EnvironmentMap.softboxes(intensity: -1) }
}

@Test func legacyHDRRepeatsPixelsWithinEachScanline() throws {
    let pixel = Data([128, 64, 32, 130])
    let flat = try EnvironmentMap(hdr: hdrHeader(2, 1) + pixel + pixel)
    var legacy = hdrHeader(258, 129)
    // 256 copies encoded with a zero low byte, then another literal.
    for _ in 0..<129 { legacy.append(pixel + Data([1, 1, 1, 0, 1, 1, 1, 1]) + pixel) }
    #expect(try EnvironmentMap(hdr: legacy) == flat)
    #expect(try EnvironmentMap(hdr: hdrHeader(2, 1) + pixel + Data([1, 1, 1, 1])) == flat)
    for payload in [Data([1, 1, 1, 1]) + pixel, pixel + Data([1, 1, 1, 2]), pixel + Data([1, 1, 1, 0])] {
        #expect(throws: SceneError.self) { try EnvironmentMap(hdr: hdrHeader(2, 1) + payload) }
    }
}

@Test func brightSubpixelSurvivesAndSeamWraps() throws {
    var input = hdrHeader(512, 256)
    var pixels = Data(repeating: 0, count: 512 * 256 * 4)
    let start = 128 * 512 * 4
    pixels[start] = 128
    pixels[start + 3] = 134
    input.append(pixels)
    let light = try LightProbe(EnvironmentMap(hdr: input))
    let a = light.radiance([0.000001, 0, -1])
    let b = light.radiance([-0.000001, 0, -1])
    #expect(abs(a.x - 2) < 0.01)
    #expect((a - b).length < 0.01)
    #expect(light.radiance([0, 0, -1], roughness: 0.8).x < a.x)
    #expect(light.diffuse([0, 0, -1]).x > 0)
}

@Test func rotationAndExposureSurviveSceneRoundTrip() async throws {
    let map = try EnvironmentMap(yaw: .pi / 2, intensity: 2) { n in n.z > 0 ? [1, 0, 0] : [0, 0, 1] }
    var scene = stage()
    scene.environment = map
    let decoded = try JSONDecoder().decode(Scene.self, from: JSONEncoder().encode(scene))
    #expect(decoded == scene)
    let probe = try LightProbe(map)
    #expect(probe.radiance([1, 0, 0]) == [2, 0, 0])
    #expect(probe.radiance([-1, 0, 0]) == [0, 0, 2])
    let opts = RenderOptions(width: 8, height: 8, samples: 1, bounces: 0)
    let result = try await Renderer(Frame(decoded), options: opts).render()
    let standard = try await Renderer(Frame(stage()), options: opts).render()
    #expect(result.rgb != standard.rgb)
    scene.environment?.yaw = .nan
    #expect(throws: SceneError.self) { try Frame(scene) }
}
