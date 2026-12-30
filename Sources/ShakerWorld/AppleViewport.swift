#if !os(WASI) && canImport(SwiftUI) && canImport(Metal) && canImport(MetalKit)
import MetalKit
import SwiftUI

// Apple SwiftPM clients need only system frameworks. Match the frame
// supplied by Isomer's MetalView so both hosts share the draw path.
public struct ViewportFrame {
    public let device: any MTLDevice
    public let commandQueue: any MTLCommandQueue
    public let currentDrawable: any MTLDrawable
    public let texture: any MTLTexture
    public let currentRenderPassDescriptor: MTLRenderPassDescriptor
}

@MainActor
struct NativeViewport: View {
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()
    private let draw: @MainActor (ViewportFrame) -> Void

    public init(draw: @escaping @MainActor (ViewportFrame) -> Void) {
        self.draw = draw
    }

    public var body: some View {
        if let device = Self.device, let queue = Self.queue {
            NativeSurface(device: device, queue: queue, draw: draw)
        } else {
            Text("This scene needs a Metal device.")
        }
    }
}

@MainActor
private struct NativeSurface {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let draw: @MainActor (ViewportFrame) -> Void

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let queue: any MTLCommandQueue
        var render: @MainActor (ViewportFrame) -> Void

        init(_ host: NativeSurface) {
            queue = host.queue
            render = host.draw
        }

        nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        nonisolated func draw(in view: MTKView) {
            MainActor.assumeIsolated {
                guard let device = view.device, let pass = view.currentRenderPassDescriptor,
                      let drawable = view.currentDrawable else { return }
                render(ViewportFrame(device: device, commandQueue: queue, currentDrawable: drawable,
                                    texture: drawable.texture, currentRenderPassDescriptor: pass))
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private func makeView(_ coordinator: Coordinator) -> MTKView {
        let view = MTKView(frame: .zero, device: device)
        view.delegate = coordinator
        return view
    }
}

#if os(macOS)
extension NativeSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> MTKView { makeView(context.coordinator) }
    func updateNSView(_ view: MTKView, context: Context) { context.coordinator.render = draw }
}
#else
extension NativeSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView { makeView(context.coordinator) }
    func updateUIView(_ view: MTKView, context: Context) { context.coordinator.render = draw }
}
#endif
#endif
