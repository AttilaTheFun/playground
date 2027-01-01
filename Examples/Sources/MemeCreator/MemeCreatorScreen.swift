import SwiftUI

struct MemeCreatorScreen: View {
    @State private var caption = "SHIPS EVERYWHERE"
    @State private var fontSize = 30.0
    @State private var rotation = 0.0
    @State private var offset = CGSize.zero
    @State private var committedOffset = CGSize.zero
    @State private var colorIndex = 0
    @State private var imageIndex = 0
    @State private var ownPhoto: Image?

    private let images = [
        "https://picsum.photos/id/237/600/400",
        "https://picsum.photos/id/1025/600/400",
        "https://picsum.photos/id/1062/600/400",
    ]
    private let captionColors: [Color] = [.white, .yellow, .red, .green]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                canvas
                Text("Caption").font(.headline)
                TextField("Caption text", text: $caption)
                Text("Font size: \(Int(fontSize))").font(.subheadline).foregroundColor(.secondary)
                Slider(value: $fontSize, in: 16 ... 64)
                Text("Rotation: \(Int(rotation))°").font(.subheadline).foregroundColor(.secondary)
                Slider(value: $rotation, in: -45 ... 45)
                Text("Color").font(.headline)
                colorSwatches
                Text("Background").font(.headline)
                Picker("Background", selection: $imageIndex) {
                    ForEach(0 ..< images.count, id: \.self) { index in
                        Text("Photo \(index + 1)").tag(index)
                    }
                    if ownPhoto != nil { Text("Your photo").tag(images.count) }
                }
                ChoosePhoto { image in
                    ownPhoto = image
                    imageIndex = images.count
                }
                Button("Center caption") {
                    offset = .zero
                    committedOffset = .zero
                }
                Text("Drag the caption to reposition it.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Meme Creator")
    }

    @ViewBuilder private var background: some View {
        if imageIndex == images.count, let ownPhoto {
            ownPhoto.resizable().scaledToFill()
        } else {
            AsyncImage(url: URL(string: images[imageIndex])) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(colors: [.indigo, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private var canvas: some View {
        ZStack {
            // The photo fills a fixed-height canvas as an overlay, so a
            // fill-scaled image never widens the layout (it would: scaledToFill
            // reports the filled size, and the column grows past the screen).
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 280)
                .overlay { background }
                .clipped()
                .cornerRadius(14)

            Text(caption)
                .font(.system(size: fontSize))
                .bold()
                .foregroundColor(captionColors[colorIndex])
                .shadow(color: .black, radius: 1, x: 1, y: 1)
                .rotationEffect(.degrees(rotation))
                .offset(x: offset.width, y: offset.height)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            offset = CGSize(
                                width: committedOffset.width + value.translation.width,
                                height: committedOffset.height + value.translation.height)
                        }
                        .onEnded { _ in committedOffset = offset }
                )
        }
        .frame(height: 280)
    }

    private var colorSwatches: some View {
        HStack(spacing: 12) {
            ForEach(0 ..< captionColors.count, id: \.self) { index in
                ZStack {
                    Circle()
                        .fill(captionColors[index])
                        .frame(width: 30, height: 30)
                    Circle()
                        .stroke(index == colorIndex ? Color.accentColor : Color(white: 0, opacity: 0.2),
                                lineWidth: index == colorIndex ? 3 : 1)
                        .frame(width: 30, height: 30)
                }
                .onTapGesture { colorIndex = index }
            }
        }
    }
}
