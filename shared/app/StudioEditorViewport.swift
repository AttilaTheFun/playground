#if canImport(ShakerRendering) && canImport(ShakerOffline)
import Foundation
import ImageIO
import ShakerGeometry
import ShakerOffline
import ShakerRendering
import ShakerScene
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
import SwiftUI

private struct StudioRenderKey: Equatable {
    let sites: [StudioDocument.Site]
    let context: StudioDocument.Companion?
    let camera: Camera
    let size: Point2
    let wire: Bool
}

/// Show live projected geometry during navigation. Rebuild the shaded image
/// once the camera settles, cancelling obsolete renders before displaying them.
struct StudioEditorViewport: View {
    let scene: StudioEditorScene
    let camera: Camera
    let size: Point2
    let selection: String
    let handle: Handle?
    let wire: Bool
    @State private var picture: SwiftUI.Image?
    @State private var rendered: StudioRenderKey?
    @State private var error: String?

    var body: some View {
        let key = StudioRenderKey(sites: scene.sites, context: scene.context, camera: camera, size: size, wire: wire)
        ZStack {
            Color(red: 0.078, green: 0.092, blue: 0.125)
            if !wire, rendered == key, let picture {
                // Leave gestures to the viewport. Dragging the underlying
                // image in a browser would cancel the camera gesture.
                picture.resizable().allowsHitTesting(false)
            } else {
                if scene.context != nil {
                    StudioWire(scene: scene, camera: camera, selection: selection, selected: false, context: true)
                        .stroke(Color.orange.opacity(0.25), lineWidth: 0.55)
                }
                StudioWire(scene: scene, camera: camera, selection: selection, selected: false)
                    .stroke(Color.white.opacity(0.32), lineWidth: 0.65)
                StudioWire(scene: scene, camera: camera, selection: selection, selected: true)
                    .stroke(Color.cyan.opacity(0.78), lineWidth: 0.8)
            }
            if let handle {
                StudioGuide(handle: handle)
                    .stroke([Color.red, .green, .blue][handle.axis], lineWidth: 3)
            }
            if let error { Text(error).foregroundColor(.white).padding().background(Color.black.opacity(0.75)) }
        }
        .clipped()
        .task(id: key) {
            error = nil
            guard !wire, rendered != key, size.x > 1, size.y > 1 else { return }
            do {
                try await Task.sleep(nanoseconds: 70_000_000)
                let png = try await scene.render(camera: camera, viewport: size)
                try Task.checkCancellation()
                guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    error = "Unable to display the rendered image."
                    return
                }
                picture = SwiftUI.Image(decorative: image, scale: 1)
                rendered = key
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

private struct StudioGuide: Shape {
    let handle: Handle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: CGFloat(handle.start.x), y: CGFloat(handle.start.y)))
        path.addLine(to: CGPoint(x: CGFloat(handle.end.x), y: CGFloat(handle.end.y)))
        path.addEllipse(in: CGRect(x: CGFloat(handle.end.x) - 5, y: CGFloat(handle.end.y) - 5, width: 10, height: 10))
        return path
    }
}

private struct StudioWire: Shape {
    let scene: StudioEditorScene
    let camera: Camera
    let selection: String
    let selected: Bool
    var context = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        let aspect = Float(rect.width / rect.height)
        for (i, object) in scene.frame.objects.enumerated() {
            if context {
                guard i >= scene.sites.count else { continue }
            } else {
                guard i < scene.sites.count, (scene.sites[i].id == selection) == selected else { continue }
            }
            let vertices: [CGPoint?] = object.mesh.vertices.map { vertex in
                let world = object.basis.point(vertex.position)
                guard let uv = camera.project(world, aspect: aspect), abs(uv.x) < 8, abs(uv.y) < 8 else { return nil }
                return CGPoint(x: CGFloat(uv.x) * rect.width, y: CGFloat(uv.y) * rect.height)
            }
            let indices = object.mesh.indices
            let step = max(1, indices.count / (context ? 180 : 9000)) * 3
            for j in stride(from: 0, to: indices.count, by: step) {
                guard let a = vertices[Int(indices[j])], let b = vertices[Int(indices[j + 1])],
                      let c = vertices[Int(indices[j + 2])] else { continue }
                path.move(to: a)
                path.addLine(to: b)
                path.addLine(to: c)
                path.addLine(to: a)
            }
        }
        return path
    }
}
#endif
