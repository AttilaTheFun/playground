import Foundation
import Isomer
import Metal
import ShakerGeometry
import ShakerScene

@MainActor struct Batch {
    var buffer: any MTLBuffer
    var count: Int
    init(_ device: any MTLDevice, _ s: Soup) throws {
        count = s.data.count / 2
        guard
            let gpu = s.data.withUnsafeBytes({ bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            })
        else { throw Issue("Unable to upload geometry") }
        buffer = gpu
    }
}
@MainActor final class SnowRenderer {
    var chunks = [Int: Batch]()
    let pipeline: any MTLRenderPipelineState
    let depthState: any MTLDepthStencilState
    let backdropState: any MTLDepthStencilState
    var depth: (any MTLTexture)?
    let sky: Batch
    let rider: RiderMesh
    let device: any MTLDevice
    let format: MTLPixelFormat
    init(_ frame: MetalViewFrame) throws {
        device = frame.device
        format = frame.texture.pixelFormat
        let lib = try frame.device.makeLibrary(source: Self.shader, options: nil)
        let state = MTLRenderPipelineDescriptor()
        state.vertexFunction = lib.makeFunction(name: "projectSnow")
        state.fragmentFunction = lib.makeFunction(name: "paintSnow")
        state.colorAttachments[0].pixelFormat = format
        state.depthAttachmentPixelFormat = .depth32Float
        pipeline = try frame.device.makeRenderPipelineState(descriptor: state)
        let desc = MTLDepthStencilDescriptor()
        desc.depthCompareFunction = .greater
        desc.isDepthWriteEnabled = true
        guard let ds = frame.device.makeDepthStencilState(descriptor: desc) else {
            throw Issue("Depth unavailable")
        }
        depthState = ds
        // Composite the illustration back to front. Leave the full reverse-Z
        // range for terrain, trees and the rider, even on a narrow display.
        let background = MTLDepthStencilDescriptor()
        background.depthCompareFunction = .always
        background.isDepthWriteEnabled = false
        guard let bg = frame.device.makeDepthStencilState(descriptor: background) else {
            throw Issue("Sky state unavailable")
        }
        backdropState = bg
        var s = Soup()
        s.backdropScene()
        sky = try Batch(frame.device, s)
        rider = try RiderMesh()
    }
    func draw(_ frame: MetalViewFrame, _ ride: Ride, _ time: Float) throws {
        let w = frame.texture.width
        let h = frame.texture.height
        guard w > 0, h > 0 else { return }
        if depth?.width != w || depth?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            d.storageMode = .private
            d.usage = .renderTarget
            depth = device.makeTexture(descriptor: d)
        }
        let n = Int(ride.s / 53)
        let range = (n - 1)...(n + 4)
        chunks = chunks.filter { range.contains($0.key) }
        for i in range where chunks[i] == nil {
            var s = Soup()
            s.section(i)
            chunks[i] = try Batch(device, s)
        }
        let actor = try Batch(device, rider.geometry(ride, time))
        guard let command = frame.commandQueue.makeCommandBuffer(), let depth else {
            throw Issue("Metal unavailable")
        }
        let pass = frame.currentRenderPassDescriptor
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.33, 0.47, 0.8, 1)
        pass.colorAttachments[0].loadAction = .clear
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw Issue("Missing render pass")
        }
        let s = ride.s
        let aspect = Float(w) / Float(h)
        let base = Hill.base(s)
        let lift = max(0, ride.y - base)
        let intro = ride.phase == .ready && aspect > 1
        let follow = ride.x - ride.lateral * 0.065
        let center = Hill.center(s + 21)
        let eye = V(follow + (intro ? -2.3 : 0), base + 3.0 + lift * 0.68, -s + (intro ? 3.5 : 5.0))
        let aim = V(ride.x + (center - ride.x) * 0.16 + (intro ? -0.2 : 0), base - 0.78 + lift, -s - 6)
        let cam = Camera(
            eye: eye, target: aim, up: V(-ride.bank * 0.045, 1, 0),
            verticalFOV: 0.99 + ride.surge * 0.12 + (aspect < 1 ? 0.25 : 0))
        let scale = 1 / tan(cam.verticalFOV * 0.5)
        let rows = [
            Row(cam.eye, 0), Row(cam.right, scale / aspect),
            Row(cam.vertical, scale), Row(cam.forward, 0.09),
        ]
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(backdropState)
        rows.withUnsafeBytes { bytes in
            encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
        }
        func paint(_ b: Batch) {
            encoder.setVertexBuffer(b.buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: b.count)
        }
        paint(sky)
        encoder.setDepthStencilState(depthState)
        for i in range { if let batch = chunks[i] { paint(batch) } }
        paint(actor)
        encoder.endEncoding()
        command.present(frame.currentDrawable)
        command.commit()
    }
    static let shader = """
        #include <metal_stdlib>
        using namespace metal;
        struct SnowVertex { float4 position [[position]]; float3 color; };
        struct Lens { float4 eye; float4 right; float4 up; float4 forward; };
        vertex SnowVertex projectSnow(uint id [[vertex_id]], const device float4 *points [[buffer(0)]], constant Lens& lens [[buffer(1)]]) {
            float4 p = points[2u*id];
            float3 delta = p.xyz - lens.eye.xyz*(1.0-p.w);
            float z = dot(delta,lens.forward.xyz);
            float fog = smoothstep(30.0,205.0,z)*(1.0-p.w);
            SnowVertex out;
            out.position = float4(dot(delta,lens.right.xyz)*lens.right.w+lens.eye.w*z, dot(delta,lens.up.xyz)*lens.up.w,lens.forward.w,z);
            out.color = mix(points[2u*id+1u].xyz,float3(0.90,0.79,0.85),fog);
            return out;
        }
        fragment float4 paintSnow(SnowVertex in [[stage_in]]) {
            return float4(in.color,1.0);
        }
        """
}
