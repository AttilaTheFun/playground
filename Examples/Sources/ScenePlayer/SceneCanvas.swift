import ShakerRendering
import ShakerScene
import SwiftUI

#if canImport(MetalKit) || (os(WASI) && canImport(Isomer) && canImport(Metal))
import Metal

/// A reusable Metal surface. The view supplies the current pose and owns the
/// controls. The renderer keeps mesh buffers across scrubs and camera moves.
public struct SceneCanvas: View {
    private let pose: @MainActor () throws -> ShakerScene.Scene
    @State private var renderer = Display()
    @State private var errorMessage: String?

    public init(pose: @escaping @MainActor () throws -> ShakerScene.Scene) {
        self.pose = pose
    }

    public var body: some View {
        ZStack {
            if let errorMessage {
                Text(errorMessage).padding()
            } else if !DrawingSurface.available {
                Text("This scene needs a Metal device.")
            } else {
                DrawingSurface { device, queue, drawable, texture, pass in
                    do {
                        try renderer.draw(try pose(), device, queue, drawable, texture, pass)
                    } catch {
                        errorMessage = String(describing: error)
                    }
                }
            }
        }
    }
}

@MainActor
private final class Display {
    private var device: (any MTLDevice)?
    private var viewport: MetalViewport?
    private var meshes = MeshCache()
    private var previous: ShakerScene.Scene?

    func draw(_ scene: ShakerScene.Scene, _ device: any MTLDevice, _ queue: any MTLCommandQueue,
              _ drawable: any MTLDrawable, _ texture: any MTLTexture, _ pass: MTLRenderPassDescriptor) throws {
        if self.device !== device || viewport?.format != texture.pixelFormat {
            viewport = try MetalViewport(device: device, format: texture.pixelFormat)
            self.device = device
            previous = nil
        }
        guard let viewport, let command = queue.makeCommandBuffer() else { throw ViewportError.pass }
        if previous?.roots != scene.roots || previous?.environment != scene.environment {
            try viewport.update(Frame(scene, cache: &meshes), selection: nil)
            previous = scene
        }
        try viewport.encode(camera: scene.camera, target: texture, pass: pass, command: command)
        command.present(drawable)
        command.commit()
    }
}

#elseif canImport(ShakerOffline) && canImport(ImageIO)
import Foundation
import ImageIO
import ShakerOffline

/// On hosts without a Metal view, keep one request in flight and replace
/// any waiting pose as the timeline advances. Cancelling each render on
/// every tick would leave the screen blank during playback.
public struct SceneCanvas: View {
    private let pose: @MainActor () throws -> ShakerScene.Scene
    @State private var producer: AsyncStream<Picture>.Continuation?
    @State private var picture: SwiftUI.Image?
    @State private var message: String?

    public init(pose: @escaping @MainActor () throws -> ShakerScene.Scene) {
        self.pose = pose
    }

    public var body: some View {
        GeometryReader { geometry in
            if let scene = try? pose() {
                let frame = Picture(scene: scene, size: geometry.size)
                ZStack {
                    Color.black
                    if let message {
                        Text(message).foregroundColor(.white)
                    } else if let picture {
                        picture.resizable().scaledToFit()
                    } else {
                        ProgressView()
                    }
                }
                .onChange(of: frame) { _, next in _ = producer?.yield(next) }
                .task {
                    // A cancelled iterator permanently closes its stream.
                    // Reappearance gets a new one, seeded even for a still pose.
                    guard !Task.isCancelled else { return }
                    let requests = AsyncStream<Picture>.makeStream(bufferingPolicy: .bufferingNewest(1))
                    producer?.finish()
                    producer = requests.continuation
                    requests.continuation.yield(frame)
                    defer { requests.continuation.finish() }
                    let painter = Painter()
                    var refinement: Task<Void, Never>?
                    defer { refinement?.cancel() }
                    for await next in requests.stream {
                        refinement?.cancel()
                        do {
                            let png = try await painter.draw(next, still: false)
                            try Task.checkCancellation()
                            present(png)
                        } catch is CancellationError { break }
                        catch {
                            message = error.localizedDescription
                            continue
                        }

                        // Supersample a still pose once. A new frame cancels
                        // this work before rendering the next quick pass.
                        refinement = Task {
                            do { try await Task.sleep(for: .milliseconds(300)) }
                            catch { return }
                            // If the larger render fails, retain the quick pass.
                            guard let png = try? await painter.draw(next, still: true),
                                  !Task.isCancelled else { return }
                            present(png)
                        }
                    }
                }
            } else {
                Text("Couldn’t construct this scene.")
            }
        }
    }

    private func present(_ png: Data) {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { message = "Couldn’t display this frame."; return }
        picture = SwiftUI.Image(decorative: image, scale: 1)
        message = nil
    }
}

private struct Picture: Equatable, Sendable {
    let scene: ShakerScene.Scene
    let size: CGSize
}

private actor Painter {
    private var cache = MeshCache()

    func draw(_ picture: Picture, still: Bool) async throws -> Data {
        try Task.checkCancellation()
        let size = picture.size
        // A finer grid keeps the same light sampling as the live pass.
        // Cap both the texture and the ray count on large desktop screens.
        let longEdge = max(1, size.width, size.height)
        let scale = still ? min(2, 1440 / longEdge) : min(1, 640 / longEdge)
        let options = RenderOptions(width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale)),
                                    samples: 1, bounces: 0, ambient: 0.6)
        let frame = try Frame(picture.scene, cache: &cache)
        let renderer = try Renderer(frame, options: options)
        return try await renderer.render().png()
    }
}
#else
#error("ScenePlayer needs a Metal view or ShakerOffline with ImageIO.")
#endif
