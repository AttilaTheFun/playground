#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ImageIO
@_spi(Office) import ShakerMedia
import SwiftUI

/// SwiftUI owns a display copy. The unmodified PNG or JPEG always remains
/// in the document for edits and saves.
final class SlidePicture: Sendable {
    typealias Store = SlidePictureCache<SlidePicture>

    #if os(WASI)
    let url: URL
    private init(url: URL) { self.url = url }

    deinit {
        let name = url.absoluteString
        Task { @MainActor in BrowserProjectHost.service?.releasePicture(url: name) }
    }
    #else
    let image: CGImage
    private init(image: CGImage) { self.image = image }
    #endif

    /// The portable ImageIO on Linux and the web currently changes only
    /// the reported size. Ask those hosts to shrink the actual pixels too.
    static func preview(_ data: Data, _ size: SlidePictureSize) async -> Store.Render? {
        guard !Task.isCancelled else { return nil }
        #if os(WASI)
        // Browser image elements and createImageBitmap can both apply
        // camera orientation, even with imageOrientation set to "none".
        // Render the same stored pixel order as the native editors.
        guard let copy = try? OfficePicture.export(data, name: "preview") else { return nil }
        return await browserPreview(copy, size)
        #else
        let cost = size.width * size.height * 4
        #if os(Linux)
        let resized = size.shrinks ? LinuxSlidePreview.resized(data, width: size.width, height: size.height) : data
        guard let sourceData = resized else { return nil }
        let retained = size.shrinks ? sourceData.count : 0
        #else
        let sourceData = data
        let retained = 0
        #endif
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
        ]
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return Store.Render(picture: SlidePicture(image: image), bytes: cost + retained)
        #endif
    }

    #if os(WASI)
    @MainActor private static func browserPreview(_ data: Data, _ size: SlidePictureSize) async -> Store.Render? {
        guard !Task.isCancelled, let host = BrowserProjectHost.service,
              let name = try? await host.previewPicture(bytes: Array(data), width: Int32(size.width),
                                                        height: Int32(size.height), shrink: size.shrinks),
              name.hasPrefix("blob:"), let url = URL(string: name) else { return nil }
        // Allow for both decoded RGBA and the encoded browser Blob.
        return Store.Render(picture: SlidePicture(url: url), bytes: size.width * size.height * 8)
    }
    #endif
}

private struct PictureStoreKey: EnvironmentKey {
    static let defaultValue: SlidePicture.Store? = nil
}

extension EnvironmentValues {
    var slidePictures: SlidePicture.Store? {
        get { self[PictureStoreKey.self] }
        set { self[PictureStoreKey.self] = newValue }
    }
}

/// Switching from the editor to Present keeps the same cache. Closing
/// the document releases its cache (including any temporary browser URLs).
struct SlidePictureScope: ViewModifier {
    @State private var pictures = SlidePicture.Store { data, size in
        await SlidePicture.preview(data, size)
    }

    func body(content: Content) -> some View {
        content.environment(\.slidePictures, pictures)
            .onDisappear { [pictures] in Task { await pictures.clear() } }
    }
}
#endif
