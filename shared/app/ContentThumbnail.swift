#if canImport(ShakerEditor) && canImport(ShakerWorkspace) && canImport(ShakerMedia) && canImport(ShakerOffline)
import Foundation
import ImageIO
import ShakerMedia
import ShakerWorkspace
import SwiftUI

/// The grid's cell is a view of the authored document. Opening a thumbnail
/// always goes back through the project session and its current source binding.
struct ContentThumbnail: View {
    let document: ProjectContent.Document
    let content: ProjectContent
    let package: SwiftPackageFolder
    let revision: UUID
    let previews: ContentProjections
    @State private var result: Presentation?

    private struct Presentation {
        let key: ContentProjections.Key
        var image: Image?
        var waveform: [Double]?
        var length: String?
    }

    var body: some View {
        let key = ContentProjections.Key(project: package.directory.identity,
                                         document: document.id, revision: revision)
        Color.secondary.opacity(0.09)
            .aspectRatio(1.6, contentMode: .fit)
            .overlay {
                if case .deck(let deck) = content.media(document.primary), let first = deck.slides.first {
                    SlidePreview(deck: deck, slide: first)
                        .modifier(SlidePictureScope())
                        .allowsHitTesting(false)
                } else if let result, result.key == key, let image = result.image {
                    image.resizable().scaledToFit()
                } else if let result, result.key == key, let peaks = result.waveform, !peaks.isEmpty {
                    ZStack(alignment: .bottomTrailing) {
                        WaveformShape(peaks: peaks)
                            .fill(Color.accentColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 24)
                        if let length = result.length {
                            Text(verbatim: length)
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .padding(8)
                        }
                    }
                } else {
                    Image(systemName: document.primary.symbol).font(.largeTitle).foregroundStyle(.tint)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: key) {
                do {
                    let data = try await previews.image(key, document: document, content: content, folder: package)
                    try Task.checkCancellation()
                    var display = Presentation(key: key)
                    switch data {
                    case .picture(let png):
                        if let source = CGImageSourceCreateWithData(png as CFData, nil),
                           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                            display.image = Image(decorative: image, scale: 1)
                        }
                    case .sound(let peaks, let seconds):
                        display.waveform = peaks
                        display.length = mediaNumber(seconds) + " s"
                    case nil: break
                    }
                    result = display
                } catch {
                    // Selecting the item opens its own diagnostic with the
                    // details needed for recovery. The card stays usable.
                    if !Task.isCancelled { result = nil }
                }
            }
    }
}
#endif
