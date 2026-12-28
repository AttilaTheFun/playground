import Foundation
import Isomer
import Metal
import ShakerExamples
import ShakerMetal
import ShakerRendering
import SwiftUI

@MainActor
final class Display {
    var viewport: MetalViewport?
    func draw(_ frame: MetalViewFrame) throws {
        if viewport == nil {
            let candidate = try MetalViewport(device: frame.device, format: frame.texture.pixelFormat)
            try candidate.update(Frame(Countertop.scene()), selection: nil)
            viewport = candidate
        }
        guard let command = frame.commandQueue.makeCommandBuffer(), let viewport else { return }
        try viewport.encode(
            camera: Countertop.camera(tick: 0), target: frame.texture, pass: frame.currentRenderPassDescriptor,
            command: command)
        command.present(frame.currentDrawable)
        command.commit()
    }
}

struct Workspace: View {
    @State private var display = Display()
    @State private var failure = ""
    var body: some View {
        if failure.isEmpty {
            MetalView { frame in
                do { try display.draw(frame) } catch { failure = String(describing: error) }
            }
        } else {
            Text(failure)
        }
    }
}

@main
struct Studio: App {
    var body: some Scene { WindowGroup("Shaker Studio") { Workspace() } }
}
