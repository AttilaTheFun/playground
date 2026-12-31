#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import Metal
import ShakerGeometry
import ShakerScene
import ShakerWorld

struct OrbitIssue: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private typealias Column = SIMD4<Float>

private struct SceneFrame {
    var eye, right, vertical, forward: Column
    var origin = Column.zero
    var x = Column(1, 0, 0, 0)
    var y = Column(0, 1, 0, 0)
    var z = Column(0, 0, 1, 0)
    var light, pilot, eclipse, sight: Column
}

@MainActor private struct Surface {
    let buffer: any MTLBuffer
    let vertices: Int

    init(_ device: any MTLDevice, mesh: OrbitMesh) throws {
        try self.init(device, mesh.data, count: mesh.count)
    }

    init(_ device: any MTLDevice, _ values: [Column], count: Int) throws {
        guard !values.isEmpty, let result = values.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }) else { throw OrbitIssue("Couldn’t upload the world.") }
        buffer = result
        vertices = count
    }
}

@MainActor final class OrbitRenderer {
    let device: any MTLDevice
    let format: MTLPixelFormat
    private let sky, land: any MTLRenderPipelineState
    private let always, depth: any MTLDepthStencilState
    private var target: (any MTLTexture)?
    private var multisample: (any MTLTexture)?
    private let samples: Int
    private let triangle: Surface
    private enum IslandGeometry {
        case pending(OrbitMesh)
        case uploaded(Surface)
    }
    private typealias Island = (radius: Float, extent: Float, geometry: IslandGeometry)
    private var planets: [Int: Island] = [:]
    private var dynamic = OrbitMesh()

    convenience init(_ frame: ViewportFrame) throws {
        try self.init(device: frame.device, format: frame.texture.pixelFormat)
    }

    init(device gpu: any MTLDevice, format: MTLPixelFormat) throws {
        device = gpu
        self.format = format
        let count = gpu.supportsTextureSampleCount(4) ? 4 : 1
        samples = count
        let library = try gpu.makeLibrary(source: OrbitLight.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String) throws -> any MTLRenderPipelineState {
            let state = MTLRenderPipelineDescriptor()
            if vertex == "localLight" {
                // Let Metal fetch the interleaved position, normal and color.
                // Some mobile GPUs truncate dynamic storage reads for larger meshes.
                let descriptor = MTLVertexDescriptor()
                for attribute in 0..<3 {
                    descriptor.attributes[attribute].format = .float4
                    descriptor.attributes[attribute].bufferIndex = 0
                    descriptor.attributes[attribute].offset = attribute * MemoryLayout<Column>.stride
                }
                descriptor.layouts[0].stride = 3 * MemoryLayout<Column>.stride
                state.vertexDescriptor = descriptor
            }
            state.rasterSampleCount = count
            state.vertexFunction = library.makeFunction(name: vertex)
            state.fragmentFunction = library.makeFunction(name: fragment)
            state.colorAttachments[0].pixelFormat = format
            state.depthAttachmentPixelFormat = .depth32Float
            return try gpu.makeRenderPipelineState(descriptor: state)
        }
        sky = try pipeline("heavens", "galaxy")
        land = try pipeline("localLight", "coloredLight")
        func test(_ write: Bool) throws -> any MTLDepthStencilState {
            let state = MTLDepthStencilDescriptor()
            state.depthCompareFunction = write ? .greater : .always
            state.isDepthWriteEnabled = write
            guard let value = gpu.makeDepthStencilState(descriptor: state) else { throw OrbitIssue("No depth state.") }
            return value
        }
        depth = try test(true)
        always = try test(false)
        triangle = try Surface(gpu, [Column(-1,-1,0,1), Column(3,-1,0,1), Column(-1,3,0,1)], count: 3)
    }

    private func island(_ body: FlightPlanet, in frustum: OrbitFrustum) throws -> Surface? {
        let distance = (body.center - frustum.eye).length - body.radius
        let detail = distance < 8 ? 2 : distance < 24 ? 1 : 0
        let key = body.id.rawValue * 3 + detail
        let model: Island
        if let cached = planets[key], body.radius == cached.radius {
            model = cached
        } else {
            let mesh = Islands.mesh(body.id.rawValue, radius: body.radius, detail: detail)
            model = (body.radius, mesh.enclosingRadius, .pending(mesh))
            planets[key] = model
        }
        guard frustum.intersects(body.center, radius: model.extent) else { return nil }
        switch model.geometry {
        case .uploaded(let surface): return surface
        case .pending(let mesh):
            let surface = try Surface(device, mesh: mesh)
            planets[key] = (body.radius, model.extent, .uploaded(surface))
            return surface
        }
    }

    func draw(_ frame: ViewportFrame, flight: Flight, camera: Camera, titleTime: Float, input: FlightInput,
              intro: Float, walkingGuide: Bool) throws {
        guard frame.texture.width > 0, frame.texture.height > 0 else { return }
        let command = try encode(texture: frame.texture, queue: frame.commandQueue,
                                 pass: frame.currentRenderPassDescriptor,
                                 flight: flight, camera: camera, time: intro == 1 ? titleTime : flight.localTime,
                                 input: input, intro: intro, titleTime: titleTime, walkingGuide: walkingGuide)
        #if os(macOS)
        OrbitBenchmark.active?.observe(command)
        #endif
        command.present(frame.currentDrawable)
        command.commit()
    }

    func encode(texture: any MTLTexture, queue: any MTLCommandQueue, pass: MTLRenderPassDescriptor,
                flight: Flight, camera: Camera, time: Float, input: FlightInput, intro: Float,
                titleTime: Float = 0, walkingGuide: Bool = false) throws -> any MTLCommandBuffer {
        let w = texture.width, h = texture.height
        guard camera.isValid else { throw OrbitIssue("Invalid camera.") }
        if target?.width != w || target?.height != h {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            desc.storageMode = .private
            desc.usage = .renderTarget
            if samples > 1 {
                desc.textureType = .type2DMultisample
                desc.sampleCount = samples
                desc.pixelFormat = format
                guard let color = device.makeTexture(descriptor: desc) else { throw OrbitIssue("No multisample color.") }
                multisample = color
                desc.pixelFormat = .depth32Float
            }
            target = device.makeTexture(descriptor: desc)
        }
        guard let target, let command = queue.makeCommandBuffer() else {
            throw OrbitIssue("Couldn't start the frame.")
        }
        if let multisample {
            pass.colorAttachments[0].texture = multisample
            pass.colorAttachments[0].resolveTexture = texture
            pass.colorAttachments[0].storeAction = .multisampleResolve
        }
        pass.depthAttachment.texture = target
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.05,0.08,0.18,1)
        let up = flight.up
        let right = flight.right
        let forward = flight.forward
        let sun = (up * 0.78 - right * 0.55 - forward * 0.3).normalized()
        let frustum = OrbitFrustum(camera, width: w, height: h)
        let eclipse = flight.planet(.eclipse)
        let feet = FollowCamera.pilotOrigin(flight) + up * (flight.canLaunch ? 0.056 : 0)
        let sight = feet + up * 0.82 - camera.eye
        var view = SceneFrame(eye: Column(camera.eye, time), right: frustum.right,
                              vertical: frustum.vertical, forward: frustum.forward,
                              light: Column(sun, flight.dawn), pilot: Column(flight.position, flight.airTime),
                              eclipse: Column(eclipse.center, eclipse.radius),
                              sight: Column(sight, 1 / max(0.01, sight.lengthSquared)))
        dynamic.data.removeAll(keepingCapacity: true)
        dynamic.animatingIslands(flight, time: time, frustum: frustum)
        dynamic.homecoming(flight, time: flight.localTime)
        dynamic.markers(flight, time: time, intro: intro, frustum: frustum)
        if intro < 0.25 {
            let guide = walkingGuide ? WalkingGuide(flight, camera: camera, aspect: Float(w) / Float(h)) : nil
            dynamic.signals(flight, time: time, guide: guide)
        }
        let objects: Surface? = if dynamic.data.isEmpty { nil } else { try Surface(device, mesh: dynamic) }
        let pilot = try Surface(device, mesh: Pilot.mesh(PilotPose(
            time: flight.localTime + intro*time, speed: flight.speed, airTime: flight.airTime, landingAge: flight.landingAge,
            stride: flight.walkDistance * (2 * .pi / 1.75), lean: input.turn, aim: input.action ? 1 : 0,
            intro: intro, titleTime: titleTime)))
        let visible = try flight.planets.compactMap { body -> (FlightPlanet, Surface)? in
            guard body.id != .eclipse, let surface = try island(body, in: frustum) else { return nil }
            return (body, surface)
        }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw OrbitIssue("Couldn’t encode the frame.")
        }
        func draw(_ surface: Surface, sky: Bool = false) {
            withUnsafeBytes(of: &view) { bytes in
                encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
                encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
            }
            encoder.setVertexBuffer(surface.buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: surface.vertices)
        }
        encoder.setDepthStencilState(always)
        encoder.setRenderPipelineState(sky)
        draw(triangle, sky: true)
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(land)
        if let objects { draw(objects) }
        for (body, batch) in visible {
            let r = body.rotation
            let ceiling = body.id == .ember && flight.inverted ? body.radius + EmberStrip.height : 0
            view.origin = Column(body.center, body.radius)
            view.x = Column(r.rotate([1,0,0]), ceiling)
            view.y = Column(r.rotate([0,1,0]), 0)
            view.z = Column(r.rotate([0,0,1]), 0)
            draw(batch)
        }
        let yaw = Quaternion(axis: up, radians: -2.72 * intro)
        view.origin = Column(feet, 0)
        view.x = Column(yaw.rotate(right),0)
        view.y = Column(up,0)
        view.z = Column(yaw.rotate(-forward),0)
        draw(pilot)
        encoder.endEncoding()
        return command
    }
}
#endif
