import Foundation
import ShakerOffline
import ShakerScene
import SwiftUI

/// Used on browsers without an adapter. Only one frame may be in flight.
/// Keep the previous image during navigation and refine once playback stops.
struct SoftwarePreview: View {
    let session: Session
    let size: CGSize
    @State private var url: URL?
    @State private var failure = ""

    var body: some View {
        ZStack {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().frame(width: size.width, height: size.height)
                } placeholder: {
                    ProgressView()
                }
            } else if failure.isEmpty {
                ProgressView()
            }
            if !failure.isEmpty { Text(failure).foregroundColor(Ink.amber) }
        }.frame(width: size.width, height: size.height)
            .task(id: size) { await render() }
    }

    @MainActor
    private func render() async {
        guard size.width > 1, size.height > 1 else { return }
        var previous: (UInt64, Camera, Bool)?
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 35_000_000)
                session.advance()
                let key = (session.invalidated, session.camera, session.playing)
                if let previous, previous == key { continue }
                previous = key
                let scale = min(1, (session.playing ? 220 : 560) / max(size.width, size.height))
                let options = RenderOptions(
                    width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale)), samples: 1,
                    bounces: 0, workers: 1)
                let renderer = try Renderer(session.frame, options: options)
                let image = try await renderer.render(camera: key.1)
                try Task.checkCancellation()
                url = URL(string: "data:image/png;base64," + image.png().base64EncodedString())
                failure = ""
            } catch is CancellationError { return } catch {
                session.playing = false
                failure = String(describing: error)
            }
        }
    }
}
