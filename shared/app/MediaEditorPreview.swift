#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ImageIO
import ShakerMedia
import ShakerOffline
import SwiftUI

func mediaNumber(_ number: Double) -> String {
    #if os(WASI) || os(Android)
    String((number * 100).rounded() / 100)
    #else
    number.formatted(.number.precision(.fractionLength(2)))
    #endif
}

struct WaveformShape: Shape {
    nonisolated static let displayHeight: CGFloat = 156
    let peaks: [Double]

    func path(in rect: CGRect) -> Path {
        let step = rect.width / CGFloat(peaks.count)
        var path = Path()
        for (i, peak) in peaks.enumerated() {
            // Keep the minimum bar height proportional too. A one-point
            // minimum makes every recording identical in a unit square.
            let h = rect.height * max(1 / Self.displayHeight, CGFloat(peak))
            path.addRect(CGRect(x: rect.minX + CGFloat(i) * step, y: rect.midY - h / 2, width: step, height: h))
        }
        return path
    }
}

struct MediaAudioPreview: View {
    let audio: PCMBuffer?
    var playInstrument: ((PCMBuffer) -> Void)? = nil
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Reserve the player height while rendering so input controls
            // don't move under the pointer when a preview finishes.
            if let audio {
                #if os(WASI) || os(Linux) || os(iOS) || os(macOS)
                AuditionView(labels: ["Preview"], buffers: [audio], scores: [nil])
                    .id(revision)
                    .frame(minHeight: 170)
                #else
                WaveformShape(peaks: audio.peaks(columns: 512))
                    .fill(Color.accentColor)
                    .frame(height: WaveformShape.displayHeight)
                    .background(Color.secondary.opacity(0.08))
                #endif
            } else {
                ProgressView().frame(height: 170)
            }
            MediaAudioInfo(audio: audio, playInstrument: playInstrument)
            #if os(Android)
            MediaPlayback(audio: audio)
            #endif
        }
        .onChange(of: audio) { _, _ in revision &+= 1 }
    }
}

/// Export the selected version before any playback gain or looping.
struct MediaAudioInfo: View {
    let audio: PCMBuffer?
    var playInstrument: ((PCMBuffer) -> Void)? = nil

    var body: some View {
        HStack {
            if let audio {
                Text("\(audio.sampleRate) Hz · \(audio.channels) ch · \(mediaNumber(audio.duration)) s")
                    .font(.caption)
                Spacer()
                #if os(macOS) || os(iOS) || os(Linux) || os(WASI)
                if let playInstrument {
                    Button("Keyboard") { playInstrument(audio) }
                        .accessibilityHint(Text("Play and record the rendered sound"))
                        .accessibilityIdentifier("audio-play-keyboard")
                }
                #endif
                #if os(macOS) || os(iOS)
                MediaExportButton(label: "Export WAV…", type: .wav, bytes: audio.wav)
                #elseif os(WASI)
                Button("Download WAV") {
                    BrowserProjectHost.service?.downloadMedia(image: false, base64: audio.wav().base64EncodedString())
                }
                #endif
            } else { Text("Rendering audio…").font(.caption) }
        }
        .frame(minHeight: 40)
    }
}

extension RGBImage {
    func previewScale(in size: CGSize) -> CGFloat {
        max(0.001, min(size.width / CGFloat(width), size.height / CGFloat(height)))
    }

    @MainActor func previewPicture() async throws -> SwiftUI.Image {
        let png = await Task.detached {
            ShakerOffline.Image(width: width, height: height, rgb: pixels).png()
        }.value
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw MediaFailure.invalidImage }
        return SwiftUI.Image(decorative: frame, scale: 1)
    }
}

struct MediaImagePreview: View {
    let image: RGBImage
    @State private var displayed: RGBImage?
    @State private var picture: SwiftUI.Image?

    var body: some View {
        GeometryReader { proxy in
            let scale = image.previewScale(in: proxy.size)
            ZStack {
                if displayed == image {
                    if let picture {
                        picture.resizable()
                            .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                            .allowsHitTesting(false)
                    } else {
                        Text("This image could not be displayed.").foregroundStyle(.red)
                    }
                } else { ProgressView() }
            }
            .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 340)
        .task(id: image) {
            let next = try? await image.previewPicture()
            guard !Task.isCancelled else { return }
            picture = next
            displayed = image
        }
        HStack {
            Text("\(image.width) × \(image.height) px").font(.caption)
            Spacer()
            MediaImageExport(image: image)
        }
    }
}

#if os(macOS) || os(iOS)
import CoreGraphics
import UniformTypeIdentifiers

private struct MediaImageExport: View {
    let image: RGBImage
    var body: some View {
        MediaExportButton(label: "Export BMP…", type: .bmp, bytes: image.bmp)
    }
}

struct MediaOutputFile: FileDocument {
    static var readableContentTypes: [UTType] { [.bmp, .wav, .swiftSource] }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw MediaFailure.invalidSource }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct MediaExportButton: View {
    let label: String
    let type: UTType
    let bytes: () -> Data
    @State private var file: MediaOutputFile?
    @State private var exporting = false
    @State private var issue: String?

    var body: some View {
        Button(label) {
            file = MediaOutputFile(bytes: bytes())
            exporting = true
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: type,
                      defaultFilename: type == .wav ? "Audio" : "Image") { result in
            file = nil
            if case .failure(let error) = result { issue = error.localizedDescription }
            else { issue = nil }
        }
        if let issue { Text(issue).foregroundStyle(.red) }
    }
}

struct MediaImportButton: View {
    let label: String
    let image: Bool
    let load: (Data) throws -> Void
    @State private var choosing = false
    @State private var selection: URL?
    @State private var issue: String?

    // A picked file can live in iCloud. Hold the grant only for the
    // bounded read, off the main actor, including on cancellation.
    private nonisolated static func read(_ url: URL, limit: Int) throws -> Data {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true
        else { throw MediaFailure.invalidSource }
        guard let size = attributes.fileSize, (0...limit).contains(size) else { throw MediaFailure.limit }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try Task.checkCancellation()
        let data = try file.read(upToCount: size + 1) ?? Data()
        guard data.count == size else { throw MediaFailure.invalidSource }
        return data
    }

    var body: some View {
        Button(label) { choosing = true }
            .disabled(selection != nil)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [image ? .image : .wav]) { result in
                do {
                    selection = try result.get()
                    issue = nil
                } catch { issue = error.localizedDescription }
            }
            .task(id: selection) {
                guard let selection else { return }
                let limit = image ? 16_777_216 : MediaDocument.resourceByteLimit
                let read = Task.detached(priority: .userInitiated) { try Self.read(selection, limit: limit) }
                do {
                    let data = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
                    try Task.checkCancellation()
                    try load(data)
                } catch {
                    guard !Task.isCancelled else { return }
                    issue = error.localizedDescription
                }
                self.selection = nil
            }
        if selection != nil { ProgressView("Opening…") }
        if image {
            Text("Supported BMP files keep their resolution. Other images convert to RGB on white, up to 864 px on the long side.")
                .font(.caption)
        }
        if let issue { Text(issue).foregroundStyle(.red) }
    }
}

func readMediaImage(_ data: Data) throws -> RGBImage {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 864,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { throw MediaFailure.invalidImage }
    let width = frame.width, height = frame.height
    var rgba = [UInt8](repeating: 255, count: width * height * 4)
    try rgba.withUnsafeMutableBytes { bytes in
        guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw MediaFailure.invalidImage }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var pixels = [UInt8]()
    pixels.reserveCapacity(width * height * 3)
    for i in stride(from: 0, to: rgba.count, by: 4) { pixels += rgba[i..<i + 3] }
    return try RGBImage(width: width, height: height, pixels: pixels)
}
#elseif !os(WASI) && !os(Android)
private struct MediaImageExport: View {
    let image: RGBImage
    var body: some View { EmptyView() }
}

#if !os(Linux)
struct MediaImportButton: View {
    let label: String
    let image: Bool
    let load: (Data) throws -> Void
    var body: some View { EmptyView() }
}
#else
struct MediaImportButton: View {
    let label: String
    let image: Bool
    let load: (Data) throws -> Void
    @State private var choosing = false

    var body: some View {
        if choosing {
            LinuxImportPanel(title: label.hasSuffix("…") ? String(label.dropLast()) : label, image: image, load: load) {
                choosing = false
            }
        } else { Button(label) { choosing = true } }
    }
}

private enum LinuxMediaReview: Sendable {
    case picture(LinuxImageSelection)
    case audio(LinuxWAVSelection)

    var bytes: Data {
        switch self {
        case .picture(let value): value.data
        case .audio(let value): value.data
        }
    }
}

private struct LinuxImportPanel: View {
    let title: String
    let image: Bool
    let load: (Data) throws -> Void
    let dismiss: () -> Void
    @State private var path = ""
    @State private var opening: String?
    @State private var selection: LinuxMediaReview?
    @State private var issue: String?

    private func open() {
        guard !path.isEmpty, opening == nil else { return }
        issue = nil
        opening = path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selection {
                switch selection {
                case .audio(let audio):
                    Text(verbatim: audio.name).font(.headline).lineLimit(1)
                    Text("\(audio.sampleRate) Hz · \(audio.channels) ch · \(mediaNumber(audio.duration)) s")
                        .font(.caption)
                case .picture(let picture):
                    Text(verbatim: picture.name).font(.headline).lineLimit(1)
                    MediaImagePreview(image: picture.image)
                }
                Button(image ? "Choose Image…" : "Choose WAV…") {
                    self.selection = nil
                    issue = nil
                }
            } else {
                Text(title).font(.headline)
                TextField(image ? "Full path to a BMP, PNG or JPEG" : "Full path to a WAV file", text: $path)
                    .plainTextEntry()
                    .onSubmit(open)
                    .disabled(opening != nil)
                    .accessibilityIdentifier(image ? "media-image-path" : "media-wav-path")
                Text("Up to 4 MiB. The original file stays unchanged.").font(.caption)
                if image {
                    Text("24-bit BMPs keep their resolution. PNG and JPEG convert to RGB on white, up to 864 px on the long side.")
                        .font(.caption)
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Cancel", action: dismiss)
                if let selection {
                    Button(title) {
                        do {
                            try load(selection.bytes)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }
                } else if opening != nil {
                    ProgressView()
                } else {
                    Button("Open", action: open).disabled(path.isEmpty)
                }
            }
        }
        .task(id: opening) {
            guard let opening else { return }
            defer { if !Task.isCancelled { self.opening = nil } }
            do {
                let result: LinuxMediaReview = try await officeFileWork { [image] in
                    if image { return .picture(try LinuxImageSelection(path: opening)) }
                    return .audio(try LinuxWAVSelection(path: opening))
                }
                if path == opening { selection = result }
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
#endif

func readMediaImage(_ data: Data) throws -> RGBImage { try RGBImage(bmp: data) }
#endif
#endif
