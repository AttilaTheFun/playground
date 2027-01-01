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
    let peaks: [Double]

    func path(in rect: CGRect) -> Path {
        let step = rect.width / CGFloat(peaks.count)
        var path = Path()
        for (i, peak) in peaks.enumerated() {
            let h = max(1, rect.height * CGFloat(peak))
            path.addRect(CGRect(x: CGFloat(i) * step, y: (rect.height - h) / 2, width: step, height: h))
        }
        return path
    }
}

struct MediaAudioPreview: View {
    let audio: PCMBuffer

    var body: some View {
        let peaks = audio.peaks(columns: 512)
        VStack(alignment: .leading) {
            WaveformShape(peaks: peaks)
                .fill(Color.accentColor)
                .frame(height: 156)
                .background(Color.secondary.opacity(0.08))
            Text("\(audio.sampleRate) Hz · \(audio.channels) ch · \(mediaNumber(audio.duration)) s")
                .font(.caption)
            MediaPlayback(audio: audio)
        }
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

#if os(macOS) || os(iOS) || os(Linux)
private struct MediaPlayback: View {
    let audio: PCMBuffer
    @State private var playback: Task<Void, Never>?
    @State private var position = 0.0
    @State private var errorText: String?

    var body: some View {
        HStack {
            Button("Play") {
                guard playback == nil else { return }
                errorText = nil
                playback = Task { @MainActor in
                    defer { playback = nil; position = 0 }
                    do { try await playPreview(audio) { position = $0 } }
                    catch {
                        if !Task.isCancelled {
                            errorText = "Couldn’t play this sound. Check your audio output."
                        }
                    }
                }
            }
            .disabled(playback != nil)
            .accessibilityIdentifier("media-play")
            Button("Stop") { playback?.cancel() }
                .disabled(playback == nil)
                .accessibilityIdentifier("media-stop")
            if playback != nil {
                Text(mediaNumber(position) + " s")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("media-position")
            }
            Spacer()
            #if os(macOS) || os(iOS)
            MediaExportButton(label: "Export WAV…", type: .wav, bytes: audio.wav)
            #endif
        }
        .buttonStyle(.bordered)
        .onChange(of: audio) { _, _ in playback?.cancel(); errorText = nil }
        .onDisappear { playback?.cancel() }
        if let errorText { Text(errorText).foregroundStyle(.red) }
    }
}
#endif

#if os(macOS) || os(iOS)
import AVFoundation
import CoreGraphics
import UniformTypeIdentifiers

private struct MediaImageExport: View {
    let image: RGBImage
    var body: some View {
        MediaExportButton(label: "Export BMP…", type: .bmp, bytes: image.bmp)
    }
}

@MainActor private func playPreview(_ audio: PCMBuffer, position: @MainActor @Sendable (Double) -> Void) async throws {
    let data = await Task.detached(priority: .userInitiated) { audio.wav() }.value
    try Task.checkCancellation()
    let player = try AVAudioPlayer(data: data)
    guard player.play() else { throw MediaFailure.invalidAudio }
    defer { player.stop() }
    while player.isPlaying {
        position(player.currentTime)
        try await Task.sleep(for: .milliseconds(50))
    }
}

private struct MediaOutputFile: FileDocument {
    static var readableContentTypes: [UTType] { [.bmp, .wav] }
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
    @State private var issue: String?

    var body: some View {
        Button(label) { choosing = true }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [image ? .image : .wav]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard attributes.isRegularFile == true, attributes.isSymbolicLink != true
                    else { throw MediaFailure.invalidSource }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    guard let data = try file.read(upToCount: 16_777_217), data.count <= 16_777_216
                    else { throw MediaFailure.limit }
                    try load(data)
                    issue = nil
                } catch { issue = error.localizedDescription }
            }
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
private struct MediaPlayback: View {
    let audio: PCMBuffer
    var body: some View { EmptyView() }
}
#endif

struct MediaImportButton: View {
    let label: String
    let image: Bool
    let load: (Data) throws -> Void
    var body: some View { EmptyView() }
}

func readMediaImage(_ data: Data) throws -> RGBImage { try RGBImage(bmp: data) }
#endif
#endif
