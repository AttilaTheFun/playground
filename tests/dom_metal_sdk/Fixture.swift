import Isomer
import Metal
import SwiftUI

@main
struct Swatches: App {
    var body: some Scene { WindowGroup { Surface() } }
}

private struct Surface: View {
    @State private var visible = true
    @State private var warm = false

    var body: some View {
        VStack(spacing: 24) {
            Text(warm ? "Coral" : "Lagoon")
            if visible {
                MetalView { [warm] frame in
                    let pass = frame.currentRenderPassDescriptor
                    pass.colorAttachments[0].clearColor = warm
                        ? MTLClearColorMake(0.95, 0.22, 0.14, 1)
                        : MTLClearColorMake(0.06, 0.72, 0.8, 1)
                    guard let buffer = frame.commandQueue.makeCommandBuffer(),
                          let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
                    encoder.endEncoding()
                    buffer.present(frame.currentDrawable)
                    buffer.commit()
                }
                .frame(width: 256, height: 180)
            }
            Button(visible ? "Hide surface" : "Show surface") { visible.toggle() }
            Button("Change color") { warm.toggle() }
        }
    }
}
