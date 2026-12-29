import Foundation
import ShakerOffline
import ShakerScene
import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

#if os(iOS) || os(macOS)
// The CPU renderer already owns the pixels. Decode each frame once, without
// base64, URL loading or lifecycle-dependent network image caching.
extension SwiftUI.Image {
    init?(previewPNG data: Data) {
        #if os(iOS)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #else
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #endif
    }
}
#endif

/// Used on devices without an adapter. Only one frame may be in flight.
/// Keep the previous image during navigation and refine once playback stops.
struct SoftwarePreview: View {
    let session: Session
    let size: CGSize
    #if os(iOS) || os(macOS)
    @State private var preview: SwiftUI.Image?
    #else
    @State private var url: URL?
    #endif
    @State private var failure = ""

    var body: some View {
        ZStack {
            #if os(iOS) || os(macOS)
            if let preview {
                preview.resizable().frame(width: size.width, height: size.height)
            } else if failure.isEmpty { ProgressView() }
            #else
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().frame(width: size.width, height: size.height)
                } placeholder: {
                    ProgressView()
                }
            } else if failure.isEmpty {
                ProgressView()
            }
            #endif
            if !failure.isEmpty { Text(failure).foregroundColor(Ink.amber) }
        }.frame(width: size.width, height: size.height)
            .task(id: size) { await render() }
    }

    @MainActor
    private func render() async {
        guard size.width > 1, size.height > 1 else { return }
        session.renderedRevision = nil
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
                #if os(iOS) || os(macOS)
                preview = SwiftUI.Image(previewPNG: image.png())
                #else
                url = URL(string: "data:image/png;base64," + image.png().base64EncodedString())
                #endif
                session.renderedRevision = key.0
                failure = ""
            } catch is CancellationError { return } catch {
                session.renderedRevision = session.invalidated
                session.playing = false
                failure = String(describing: error)
            }
        }
    }
}
