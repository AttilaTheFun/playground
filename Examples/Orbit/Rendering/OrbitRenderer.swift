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
    private let always, depth: any MTLDepthStencilState
    private struct Pass {
        let sky, land: any MTLRenderPipelineState
        let samples: Int
        var target: (any MTLTexture)?
        var multisample: (any MTLTexture)?

        mutating func discardIfResized(_ texture: any MTLTexture) {
            guard let target, target.width != texture.width || target.height != texture.height else { return }
            self.target = nil
            multisample = nil
        }

        mutating func prepare(_ device: any MTLDevice, for texture: any MTLTexture) -> Bool {
            if target != nil { return true }
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: texture.width, height: texture.height, mipmapped: false)
            desc.storageMode = .private
            desc.usage = .renderTarget
            if samples > 1 {
                desc.textureType = .type2DMultisample
                desc.sampleCount = samples
            }
            guard let depth = device.makeTexture(descriptor: desc) else { return false }
            if samples > 1 {
                desc.pixelFormat = texture.pixelFormat
                guard let color = device.makeTexture(descriptor: desc) else { return false }
                multisample = color
            }
            target = depth
            return true
        }
    }
    private var standard: Pass
    private var single: Pass?
    private var makeSingle: (() throws -> Pass)?
    var canReduceSamples: Bool { makeSingle != nil || single != nil }
    var preferSingleSample = false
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
        let library = try gpu.makeLibrary(source: OrbitLight.source, options: nil)
        func descriptor(_ vertex: String, _ fragment: String) -> MTLRenderPipelineDescriptor {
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
            state.vertexFunction = library.makeFunction(name: vertex)
            state.fragmentFunction = library.makeFunction(name: fragment)
            state.colorAttachments[0].pixelFormat = format
            state.depthAttachmentPixelFormat = .depth32Float
            return state
        }
        let sky = descriptor("heavens", "galaxy")
        let land = descriptor("localLight", "coloredLight")
        func pipelines(_ samples: Int) throws -> Pass {
            sky.rasterSampleCount = samples
            land.rasterSampleCount = samples
            return try Pass(sky: gpu.makeRenderPipelineState(descriptor: sky),
                            land: gpu.makeRenderPipelineState(descriptor: land), samples: samples)
        }
        #if os(WASI)
        if count > 1, let full = try? pipelines(count) {
            standard = full
            makeSingle = { try pipelines(1) }
        } else {
            standard = try pipelines(1)
        }
        #else
        standard = try pipelines(count)
        #endif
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

    // Reuse the same shader functions, geometry and depth states. Try the
    // optional pair only once, so a failure cannot stall every following draw.
    private func singlePass(for texture: any MTLTexture) -> Pass? {
        if let build = makeSingle {
            makeSingle = nil
            single = try? build()
        }
        if single?.prepare(device, for: texture) != true { single = nil }
        return single
    }

    private func renderPass(for texture: any MTLTexture) throws -> Pass {
        standard.discardIfResized(texture)
        single?.discardIfResized(texture)
        if preferSingleSample, let pass = singlePass(for: texture) { return pass }
        if standard.prepare(device, for: texture) { return standard }
        // A larger surface may no longer fit both multisample attachments.
        guard let fallback = singlePass(for: texture) else { throw OrbitIssue("No render targets.") }
        standard = fallback
        single = nil
        return standard
    }

    private func island(_ body: FlightPlanet, in frustum: OrbitFrustum, focused: Bool) throws -> Surface? {
        let distance = (body.center - frustum.eye).length - body.radius
        let detail = focused || distance < 8 ? 2 : distance < 24 ? 1 : 0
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
              intro: Float, walkingGuide: Bool, focus: PlanetFocus? = nil) throws {
        guard frame.texture.width > 0, frame.texture.height > 0 else { return }
        let command = try encode(texture: frame.texture, queue: frame.commandQueue,
                                 pass: frame.currentRenderPassDescriptor,
                                 flight: flight, camera: camera, time: intro == 1 ? titleTime : flight.localTime,
                                 input: input, intro: intro, titleTime: titleTime, walkingGuide: walkingGuide, focus: focus)
        #if os(macOS)
        OrbitBenchmark.active?.observe(command)
        #endif
        command.present(frame.currentDrawable)
        command.commit()
    }

    func encode(texture: any MTLTexture, queue: any MTLCommandQueue, pass: MTLRenderPassDescriptor,
                flight: Flight, camera: Camera, time: Float, input: FlightInput, intro: Float,
                titleTime: Float = 0, walkingGuide: Bool = false, focus: PlanetFocus? = nil) throws -> any MTLCommandBuffer {
        let w = texture.width, h = texture.height
        guard camera.isValid else { throw OrbitIssue("Invalid camera.") }
        let mode = try renderPass(for: texture)
        guard let target = mode.target, let command = queue.makeCommandBuffer() else {
            throw OrbitIssue("Couldn't start the frame.")
        }
        if let multisample = mode.multisample {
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
        let frustum = OrbitFrustum(camera, width: focus?.viewport.side ?? w, height: focus?.viewport.side ?? h)
        let eclipse = flight.planet(.eclipse)
        let feet = FollowCamera.pilotOrigin(flight) + up * (flight.canLaunch ? 0.056 : 0)
        let sight = feet + up * 0.82 - camera.eye
        let diskAngle = intro == 1 ? eclipse.spin * time : eclipse.angle
        var view = SceneFrame(eye: Column(camera.eye, time), right: frustum.right,
                              vertical: frustum.vertical, forward: frustum.forward,
                              light: Column(sun, flight.dawn), pilot: Column(flight.position, diskAngle),
                              eclipse: Column(eclipse.center, eclipse.radius),
                              sight: Column(sight, 1 / max(0.01, sight.lengthSquared)))
        dynamic.data.removeAll(keepingCapacity: true)
        let pilot: Surface?
        if let focus {
            let body = focus.body
            view.light = Column((camera.vertical + camera.right * -0.75 - camera.forward * 0.7).normalized(), 0)
            view.sight = .zero
            view.pilot = Column(camera.eye, diskAngle)
            if body.id != .eclipse { view.eclipse = .zero }
            dynamic.orrery(body)
            dynamic.islandAccents(body.id.rawValue, radius: body.radius, center: body.center,
                                  rotation: body.rotation, distance: 0, time: time)
            dynamic.encounter(body, time: time, amount: 1)
            pilot = nil
        } else {
            dynamic.animatingIslands(flight, time: time, frustum: frustum)
            dynamic.homecoming(flight, time: flight.localTime)
            dynamic.markers(flight, time: time, intro: intro, frustum: frustum)
            if intro < 0.25 {
                let guide = walkingGuide ? WalkingGuide(flight, camera: camera, aspect: Float(w) / Float(h)) : nil
                dynamic.signals(flight, time: time, guide: guide)
            }
            pilot = try Surface(device, mesh: Pilot.mesh(PilotPose(
                time: flight.localTime + intro*time, speed: flight.speed, airTime: flight.airTime, landingAge: flight.landingAge,
                ground: flight.ground,
                stride: flight.walkDistance * (2 * .pi / 1.75), lean: input.turn, aim: input.action ? 1 : 0,
                intro: intro, titleTime: titleTime)))
        }
        let objects: Surface? = if dynamic.data.isEmpty { nil } else { try Surface(device, mesh: dynamic) }
        let visible = try flight.planets.compactMap { body -> (FlightPlanet, Surface)? in
            if let focus, body.id != focus.body.id { return nil }
            guard body.id != .eclipse, let surface = try island(body, in: frustum, focused: focus != nil) else { return nil }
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
        encoder.setRenderPipelineState(mode.sky)
        if let focus {
            let sky = focus.sky(width: w, height: h)
            view.forward = Column(sky.direction, frustum.forward.w)
            view.right.w = sky.scale.x
            view.vertical.w = sky.scale.y
        }
        // The sky has no model transform. Its origin column carries the
        // disk projection once per view, including the inspector and film.
        view.origin = OrbitLight.eclipseView(from: camera.eye - eclipse.center, angle: diskAngle)
        draw(triangle, sky: true)
        view.origin = .zero
        if let region = focus?.viewport {
            view.forward = frustum.forward
            view.right = frustum.right
            view.vertical = frustum.vertical
            encoder.setViewport(MTLViewport(originX: Double(region.x), originY: Double(region.y),
                                            width: Double(region.side), height: Double(region.side),
                                            znear: 0, zfar: 1))
        }
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(mode.land)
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
        if let pilot {
            let yaw = Quaternion(axis: up, radians: -2.72 * intro)
            view.origin = Column(feet, 0)
            view.x = Column(yaw.rotate(right),0)
            view.y = Column(up,0)
            view.z = Column(yaw.rotate(-forward),0)
            draw(pilot)
        }
        encoder.endEncoding()
        return command
    }
}
#endif
