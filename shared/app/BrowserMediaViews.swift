#if os(WASI) || os(Android)
import Foundation
import ShakerMedia
import SwiftUI

struct MediaImageExport: View {
    let image: RGBImage

    var body: some View {
        Button("Download BMP") {
            BrowserProjectHost.service?.downloadMedia(image: true, base64: image.bmp().base64EncodedString())
        }
    }
}

struct MediaPlayback: View {
    let audio: PCMBuffer?
    @State private var failed = false

    var body: some View {
        HStack {
            Button("Play") {
                guard let audio else { return }
                failed = false
                Task { @MainActor in
                    do { try await BrowserProjectHost.service?.playMedia(base64: audio.wav().base64EncodedString()) }
                    catch { failed = true }
                }
            }
            Button("Stop") { BrowserProjectHost.service?.stopMedia() }
            Spacer()
            Button("Download WAV") {
                guard let audio else { return }
                BrowserProjectHost.service?.downloadMedia(image: false, base64: audio.wav().base64EncodedString())
            }
        }
        .disabled(audio == nil)
        .onChange(of: audio) { _, _ in BrowserProjectHost.service?.stopMedia() }
        .onDisappear { BrowserProjectHost.service?.stopMedia() }
        if failed { Text("Couldn’t play this sound. Check your audio settings.").font(.footnote) }
    }
}

struct MediaImportButton: View {
    let label: String
    let image: Bool
    let load: (Data) throws -> Void
    @State private var issue: String?
    @State private var opening: UUID?

    var body: some View {
        #if os(WASI)
        let title = image ? "Import Image…" : label
        #else
        let title = image ? "Import BMP…" : label
        #endif
        Button(title) {
            guard let read = BrowserProjectHost.pickMedia(image: image) else {
                issue = "Couldn’t open the file picker."
                return
            }
            issue = nil
            let ticket = UUID()
            opening = ticket
            Task { @MainActor in
                defer { if opening == ticket { opening = nil } }
                do {
                    if let bytes = try await read(), opening == ticket { try load(bytes) }
                } catch {
                    if opening == ticket { issue = error.localizedDescription }
                }
            }
        }
        .disabled(opening != nil)
        .onDisappear { opening = nil }
        #if os(WASI)
        if image {
            Text("Choose a BMP, PNG or JPEG up to 4 MiB. PNG and JPEG convert to RGB on white, up to 864 px on the long side.")
                .font(.caption)
        }
        #endif
        if let issue { Text(issue).foregroundColor(.red) }
    }
}

func readMediaImage(_ data: Data) throws -> RGBImage { try RGBImage(bmp: data) }
#endif
