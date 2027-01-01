import SwiftUI

#if canImport(PhotosUI)
import PhotosUI
import ImageIO

struct ChoosePhoto: View {
    let choose: (Image) -> Void
    @State private var choosing = false
    @State private var selection: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        Button("Choose your own photo…") { choosing = true }
            .photosPicker(isPresented: $choosing, selection: $selection, matching: .images)
            .task(id: selection) {
                guard let selection else { return }
                failed = false
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1280,
                ]
                guard let data = try? await selection.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                else {
                    if !Task.isCancelled { failed = true }
                    return
                }
                if !Task.isCancelled { choose(Image(decorative: photo, scale: 1)) }
            }
        if failed { Text("Couldn’t load this photo. Try another.").foregroundStyle(.red) }
    }
}
#else
import PlatformServices

struct ChoosePhoto: View {
    let choose: (Image) -> Void
    @State private var selected: URL?

    var body: some View {
        if let picker = PlatformDependencies.imagePicker {
            Button("Choose your own photo…") {
                Task {
                    if let address = try? await picker.pickImage(maxDimension: 1280) {
                        selected = URL(string: address)
                    }
                }
            }
            if let selected {
                AsyncImage(url: selected) { image in
                    Color.clear.onAppear { choose(image) }
                } placeholder: { ProgressView() }
                .frame(height: 1)
            }
        }
    }
}
#endif
