#if canImport(Metal)
import Foundation
import Metal
import ShakerGeometry
import ShakerMaterials
import ShakerRendering
import ShakerScene

private typealias Row = SIMD4<Float>

public enum ViewportError: Error {
    case pipeline, storage, pass, shader
}

@MainActor
private func upload<T>(_ values: [T], device: any MTLDevice) throws -> any MTLBuffer {
    try values.withUnsafeBytes { data in
        guard let base = data.baseAddress,
            let buffer = device.makeBuffer(bytes: base, length: data.count, options: .storageModeShared)
        else { throw ViewportError.storage }
        return buffer
    }
}

private struct Primitive {
    var vertices: any MTLBuffer
    var indices: any MTLBuffer
    var count: Int
    @MainActor init(_ mesh: Mesh, device: any MTLDevice) throws {
        var rows: [Row] = []
        rows.reserveCapacity(mesh.vertices.count * 2)
        for v in mesh.vertices {
            rows.append(Row(v.position, v.uv.x))
            rows.append(Row(v.normal, v.uv.y))
        }
        vertices = try upload(rows, device: device)
        indices = try upload(mesh.indices, device: device)
        count = mesh.indices.count
    }
}

private struct Batch {
    var primitive: Primitive
    var instances: any MTLBuffer
    var count: Int
}

/// The device owns immutable mesh buffers. Edits replace instance data, while
/// navigation only changes the small camera and light constant block.
@MainActor
public final class MetalViewport {
    private let device: any MTLDevice
    private let pipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState
    private var depth: (any MTLTexture)?
    private let sunPipeline: any MTLRenderPipelineState
    private var sunDepth: (any MTLTexture)?
    private var sun: SunProjection?
    private var needsShadow = true
    private var meshes: [MeshKey: Primitive] = [:]
    private var batches: [Batch] = []
    private var layers: (any MTLBuffer)?
    private var lamps: [Row] = []
    private var environment: EnvironmentMap?
    private var radiance: (any MTLBuffer)?
    private var probeSettings = Row.zero
    public var drawCount: Int { batches.count }
    public let format: MTLPixelFormat

    public init(device: any MTLDevice, format: MTLPixelFormat) throws {
        self.device = device
        self.format = format
        let lib = try device.makeLibrary(source: Self.source, options: nil)
        let state = MTLRenderPipelineDescriptor()
        guard let vertex = lib.makeFunction(name: "projectModel"),
            let fragment = lib.makeFunction(name: "shadeModel")
        else {
            throw ViewportError.shader
        }
        state.vertexFunction = vertex
        state.fragmentFunction = fragment
        state.colorAttachments[0].pixelFormat = format
        state.depthAttachmentPixelFormat = .depth32Float
        pipeline = try device.makeRenderPipelineState(descriptor: state)
        let shadow = MTLRenderPipelineDescriptor()
        guard let caster = lib.makeFunction(name: "projectShadow") else { throw ViewportError.shader }
        shadow.vertexFunction = caster
        shadow.depthAttachmentPixelFormat = .depth32Float
        sunPipeline = try device.makeRenderPipelineState(descriptor: shadow)
        let descriptor = MTLDepthStencilDescriptor()
        // With floating-point depth, near/z keeps precision for both the
        // submillimetre faces of a dial and artwork across a room.
        descriptor.depthCompareFunction = .greater
        descriptor.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: descriptor) else { throw ViewportError.pipeline }
        depthState = ds
    }

    public func update(_ frame: Frame, selection: String?) throws {
        var geometry: [MeshKey: Primitive] = [:]
        var groups: [MeshKey: [Row]] = [:]
        var order: [MeshKey] = []
        var finishes: [Row] = [.zero]
        var positions: [Material: Int] = [:]
        for item in frame.objects {
            if geometry[item.key] == nil {
                geometry[item.key] = try meshes[item.key] ?? Primitive(item.mesh, device: device)
                order.append(item.key)
            }
            let selected = selection.map { item.path == $0 || item.path.hasPrefix($0 + "/") } ?? false
            let b = item.basis
            let sign: Float = b.determinant < 0 ? -1 : 1
            let m = item.material
            let surface = m.base
            let offset = positions[m] ?? finishes.count
            if positions[m] == nil {
                positions[m] = offset
                for layer in m.layers {
                    let code: Float
                    switch layer.finish {
                    case .varnish: code = 1
                    case .scratches: code = 2
                    case .dust: code = 3
                    case .rust: code = 4
                    case .wet: code = 5
                    case .dirt: code = 6
                    }
                    finishes.append(Row(code, layer.amount, 0, 0))
                }
            }
            let pattern: Float
            switch m.pattern {
            case .wood: pattern = 1
            case .linen: pattern = 2
            case .marble: pattern = 3
            case .leather: pattern = 4
            case .brushed: pattern = 5
            case .ceramic: pattern = 6
            case .solid: pattern = 0
            }
            let rows: [Row] = [
                Row(b.x, 0), Row(b.y, 0), Row(b.z, 0), Row(b.origin, selected ? 1 : 0),
                Row(cross(b.y, b.z) * sign, 0), Row(cross(b.z, b.x) * sign, 0), Row(cross(b.x, b.y) * sign, 0),
                Row(surface.color, surface.metallic), Row(surface.emission, surface.roughness),
                Row(pattern, m.frequency, Float(offset), Float(m.layers.count)),
            ]
            groups[item.key, default: []].append(contentsOf: rows)
        }
        var draws: [Batch] = []
        for key in order {
            guard let primitive = geometry[key], let rows = groups[key] else { throw ViewportError.storage }
            draws.append(
                Batch(primitive: primitive, instances: try upload(rows, device: device), count: rows.count / 10))
        }
        var lights: [Row] = []
        for lamp in frame.lights.prefix(4) {
            let sun = lamp.light.kind == .sun
            lights.append(Row(sun ? lamp.sun : lamp.position, sun ? 0 : 1))
            lights.append(Row(lamp.light.color * lamp.light.intensity, lamp.light.radius))
        }
        if lights.isEmpty && frame.environment == nil {
            lights = [
                [-0.4, 0.8, 0.45, 0], [2.8, 2.55, 2.4, 0.16], [0.5, 0.2, -0.7, 0], [1.4, 1.55, 1.85, 0.3],
            ]
        }
        while lights.count < 8 {
            lights.append(Row(0, 1, 0, 0))
            lights.append(.zero)
        }
        if environment?.rgbe != frame.environment?.rgbe || radiance == nil {
            let map = try frame.environment.map(LightProbe.init)
            radiance = try upload(map?.atlas ?? [Row.zero], device: device)
        }
        environment = frame.environment
        if let environment {
            probeSettings = Row(environment.yaw.remainder(dividingBy: 2 * .pi), environment.intensity, 1, 0)
        } else {
            probeSettings = .zero
        }
        layers = try upload(finishes, device: device)
        lamps = lights
        sun = frame.lights.prefix(4).contains(where: { $0.light.kind == .sun }) ? SunProjection(frame) : nil
        needsShadow = sun != nil
        batches = draws
        meshes = geometry
    }

    private func shadowMap(command: any MTLCommandBuffer) throws -> any MTLTexture {
        let side = sun == nil ? 1 : 1536
        if sunDepth?.width != side {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float,
                width: side, height: side, mipmapped: false)
            desc.storageMode = .private
            desc.usage = [.renderTarget, .shaderRead]
            sunDepth = device.makeTexture(descriptor: desc)
            needsShadow = true
        }
        guard let sunDepth else { throw ViewportError.storage }
        guard needsShadow else { return sunDepth }
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = sunDepth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth = 0
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { throw ViewportError.pass }
        defer { enc.endEncoding() }
        if let sun {
            enc.setRenderPipelineState(sunPipeline)
            enc.setDepthStencilState(depthState)
            let projection = shadowRows(sun)
            projection.withUnsafeBytes { bytes in
                if let start = bytes.baseAddress { enc.setVertexBytes(start, length: bytes.count, index: 2) }
            }
            draw(enc)
        }
        needsShadow = false
        return sunDepth
    }

    private func shadowRows(_ sun: SunProjection) -> [Row] {
        [
            Row(sun.center, Float(sun.lightIndex)), Row(sun.right, 2 / sun.width),
            Row(sun.up, sun.width / 1536), Row(sun.towardSun, 1 / sun.depth),
        ]
    }

    public func encode(
        camera: Camera, target: any MTLTexture, pass: MTLRenderPassDescriptor, command: any MTLCommandBuffer
    ) throws {
        let w = target.width
        let h = target.height
        guard w > 0, h > 0, camera.isValid else { throw ViewportError.pass }
        if depth?.width != w || depth?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            d.storageMode = .private
            d.usage = .renderTarget
            depth = device.makeTexture(descriptor: d)
        }
        guard let depth else { throw ViewportError.storage }
        let map = try shadowMap(command: command)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.095, 0.106, 0.125, 1)
        pass.colorAttachments[0].loadAction = .clear
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { throw ViewportError.pass }
        defer { enc.endEncoding() }
        enc.setRenderPipelineState(pipeline)
        enc.setDepthStencilState(depthState)
        let scale = 1 / tan(camera.verticalFOV * 0.5)
        let constants: [Row] =
            [
                Row(camera.eye, 0), Row(camera.right, scale * Float(h) / Float(w)),
                Row(camera.vertical, scale), Row(camera.forward, 0.0001),
            ] + lamps + (sun.map(shadowRows) ?? [Row(0, 0, 0, -1), .zero, .zero, .zero])
        (constants + [probeSettings]).withUnsafeBytes { bytes in
            if let data = bytes.baseAddress {
                enc.setVertexBytes(data, length: bytes.count, index: 2)
                enc.setFragmentBytes(data, length: bytes.count, index: 0)
            }
        }
        enc.setFragmentBuffer(layers, offset: 0, index: 1)
        enc.setFragmentBuffer(radiance, offset: 0, index: 2)
        enc.setFragmentTexture(map, index: 0)
        draw(enc)
    }

    private func draw(_ enc: any MTLRenderCommandEncoder) {
        for batch in batches {
            let primitive = batch.primitive
            enc.setVertexBuffer(primitive.vertices, offset: 0, index: 0)
            enc.setVertexBuffer(batch.instances, offset: 0, index: 1)
            enc.drawIndexedPrimitives(
                type: .triangle, indexCount: primitive.count, indexType: .uint32,
                indexBuffer: primitive.indices, indexBufferOffset: 0, instanceCount: batch.count)
        }
    }
}
#endif
