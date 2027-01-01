#if canImport(Metal)
import Metal
import SwiftUI

typealias DrawFrame = @MainActor (
    any MTLDevice, any MTLCommandQueue, any MTLDrawable, any MTLTexture, MTLRenderPassDescriptor
) -> Void

#if canImport(MetalKit)
import MetalKit

@MainActor
struct DrawingSurface {
    static var available: Bool { MTLCreateSystemDefaultDevice() != nil }
    let draw: DrawFrame

    final class Coordinator: NSObject, MTKViewDelegate {
        var render: DrawFrame
        private var queue: (any MTLCommandQueue)?

        init(render: @escaping DrawFrame) { self.render = render }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        @MainActor func draw(in view: MTKView) {
            guard let device = view.device, let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable else { return }
            if queue == nil { queue = device.makeCommandQueue() }
            guard let queue else { return }
            render(device, queue, drawable, drawable.texture, pass)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(render: draw) }

    func surface(_ context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.delegate = context.coordinator
        // SwiftUI already schedules updates during playback. Let static
        // scenes sleep between camera changes.
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        return view
    }
}

#if os(macOS)
extension DrawingSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView { surface(context) }
    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.render = draw
        view.needsDisplay = true
    }
}
#else
extension DrawingSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView { surface(context) }
    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.render = draw
        view.setNeedsDisplay()
    }
}
#endif
#elseif os(WASI) && canImport(Isomer)
import Isomer

struct DrawingSurface: View {
    // A web MetalView requests its device when the canvas mounts.
    static let available = true
    let draw: DrawFrame

    var body: some View {
        MetalView { frame in
            draw(frame.device, frame.commandQueue, frame.currentDrawable,
                 frame.texture, frame.currentRenderPassDescriptor)
        }
    }
}
#endif
#endif
