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

    var body: some View {
        Button(image ? "Import BMP…" : label) {
            guard let read = BrowserProjectHost.pickMedia(image: image) else {
                issue = "Couldn’t open the file picker."
                return
            }
            issue = nil
            Task { @MainActor in
                do {
                    if let bytes = try await read() { try load(bytes) }
                } catch { issue = error.localizedDescription }
            }
        }
        if let issue { Text(issue).foregroundColor(.red) }
    }
}

func readMediaImage(_ data: Data) throws -> RGBImage { try RGBImage(bmp: data) }
#endif
