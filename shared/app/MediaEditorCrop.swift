#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

/// Hold the recipe captured on entry. An existing crop is edited against
/// the pixels immediately before it, even if more effects follow it.
struct MediaCropRequest: Sendable, Equatable {
    let model: ImageRecipe
    let index: Int

    func preview() throws -> RGBImage {
        guard !model.isFrozen else { throw MediaFailure.frozen }
        if index == model.effects.count { return try model.render() }
        guard model.effects.indices.contains(index), case .crop = model.effects[index]
        else { throw MediaFailure.invalidEffect }
        return try model.replacing(effects: Array(model.effects.prefix(index))).render()
    }

    func selection(in image: RGBImage) -> CGRect {
        if model.effects.indices.contains(index),
           case let .crop(x, y, width, height) = model.effects[index] {
            return CGRect(x: x, y: y, width: width, height: height)
        }
        let dx = image.width / 10, dy = image.height / 10
        return CGRect(x: dx, y: dy, width: image.width - dx * 2, height: image.height - dy * 2)
    }

    func applying(_ rect: CGRect) throws -> ImageRecipe {
        guard let x = Int(exactly: rect.origin.x), let y = Int(exactly: rect.origin.y),
              let width = Int(exactly: rect.size.width), let height = Int(exactly: rect.size.height)
        else { throw MediaFailure.invalidEffect }
        let effect = ImageEffect.crop(x: x, y: y, width: width, height: height)
        var effects = model.effects
        if index == effects.count { effects.append(effect) }
        else if effects.indices.contains(index), case .crop = effects[index] { effects[index] = effect }
        else { throw MediaFailure.invalidEffect }
        return try model.replacing(effects: effects)
    }
}

/// Keep incomplete keyboard input local. Only a complete, bounded rectangle
/// reaches the renderer or the editor binding.
private struct CropFields: Equatable {
    var x: String
    var y: String
    var width: String
    var height: String

    init(_ rect: CGRect) {
        x = String(Int(rect.minX))
        y = String(Int(rect.minY))
        width = String(Int(rect.width))
        height = String(Int(rect.height))
    }

    func rectangle(in image: RGBImage) -> CGRect? {
        guard let x = Int(x), let y = Int(y), let width = Int(width), let height = Int(height),
              x >= 0, y >= 0, width > 0, height > 0, x <= image.width - width, y <= image.height - height
        else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

@MainActor struct MediaCropEditor: View {
    let request: MediaCropRequest
    let editing: EditorBinding<ImageRecipe>
    let close: () -> Void

    @State private var image: RGBImage?
    @State private var picture: SwiftUI.Image?
    @State private var fields = CropFields(.zero)
    @State private var issue: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Crop").font(.headline)
                    Spacer()
                    Button("Cancel", action: close)
                    Button("Apply Crop") { apply() }
                        .disabled(image.flatMap { fields.rectangle(in: $0) } == nil)
                }
                if let image, let picture {
                    let selection = fields.rectangle(in: image)
                    CropCanvas(image: image, picture: picture, selection: selection ?? request.selection(in: image)) {
                        fields = CropFields($0)
                        issue = nil
                    }
                    .frame(height: 300)
                    Text("Drag a corner to resize, drag inside to move, or draw a new box outside.")
                        .font(.caption)
                    HStack {
                        Text("\(image.width) × \(image.height) px").monospacedDigit()
                        Spacer()
                        Button("Square") {
                            let size = min(image.width, image.height)
                            fields = CropFields(CGRect(x: (image.width - size) / 2, y: (image.height - size) / 2,
                                                        width: size, height: size))
                        }
                        Button("Full Image") {
                            fields = CropFields(CGRect(x: 0, y: 0, width: image.width, height: image.height))
                        }
                    }
                    HStack {
                        field("Left", $fields.x)
                        field("Top", $fields.y)
                    }
                    HStack {
                        field("Width", $fields.width)
                        field("Height", $fields.height)
                    }
                    if selection == nil {
                        Text("Use whole pixels. The rectangle must fit inside the image and be at least 1 × 1 px.")
                            .foregroundColor(.red)
                    }
                } else if issue == nil {
                    ProgressView()
                }
                if let issue { Text(issue).foregroundColor(.red) }
            }
            .padding()
        }
        .task(id: request) {
            do {
                let input = try await Task.detached { try request.preview() }.value
                try Task.checkCancellation()
                let frame = try await input.previewPicture()
                fields = CropFields(request.selection(in: input))
                picture = frame
                image = input
            } catch is CancellationError {
                return
            } catch { issue = error.localizedDescription }
        }
        .onChange(of: fields) { _, _ in issue = nil }
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption)
            TextField(title, text: value).textFieldStyle(.roundedBorder)
        }
    }

    private func apply() {
        guard let image, let rect = fields.rectangle(in: image) else { return }
        guard editing.wrappedValue == request.model else {
            issue = "The image changed. Cancel and reopen Crop."
            return
        }
        do {
            let next = try request.applying(rect)
            if next != request.model { editing.wrappedValue = next }
            close()
        } catch {
            issue = "This crop would put a later effect outside the image. Adjust the rectangle or edit that effect first."
        }
    }
}

private struct CropCanvas: View {
    let image: RGBImage
    let picture: SwiftUI.Image
    let selection: CGRect
    let update: (CGRect) -> Void
    @State private var origin: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let width = CGFloat(image.width), height = CGFloat(image.height)
            let scale = image.previewScale(in: proxy.size)
            let box = CGRect(x: selection.minX * scale, y: selection.minY * scale,
                             width: selection.width * scale, height: selection.height * scale)
            ZStack {
                picture.resizable()
                    .frame(width: width * scale, height: height * scale)
                    .allowsHitTesting(false)
                CropOverlay(box: box, size: CGSize(width: width * scale, height: height * scale), layer: .shade).fill(Color.black.opacity(0.54))
                CropOverlay(box: box, size: CGSize(width: width * scale, height: height * scale), layer: .grid).stroke(Color.white.opacity(0.65), lineWidth: 0.8)
                CropOverlay(box: box, size: CGSize(width: width * scale, height: height * scale), layer: .border).stroke(Color.black.opacity(0.65), lineWidth: 3)
                CropOverlay(box: box, size: CGSize(width: width * scale, height: height * scale), layer: .border).stroke(Color.white, lineWidth: 1.5)
                CropOverlay(box: box, size: CGSize(width: width * scale, height: height * scale), layer: .corners).fill(Color.white)
            }
            .frame(width: width * scale, height: height * scale)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { event in
                let initial = origin ?? selection
                origin = initial
                update(Self.drag(initial, from: event.startLocation, to: event.location,
                                 scale: scale, size: CGSize(width: width, height: height)))
            }.onEnded { _ in origin = nil })
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Map view-space points to integer pixel edges on the original drag
    /// rectangle. Never accumulate rounding error across pointer events.
    static func drag(_ box: CGRect, from start: CGPoint, to end: CGPoint, scale: CGFloat, size: CGSize) -> CGRect {
        guard start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite,
              scale.isFinite, scale > 0 else { return box }
        let x = start.x / scale, y = start.y / scale
        let px = min(size.width, max(0, (end.x / scale).rounded()))
        let py = min(size.height, max(0, (end.y / scale).rounded()))
        let inside = box.contains(CGPoint(x: x, y: y))
        let nearX = min(abs(x - box.minX), abs(x - box.maxX)) <= min(18 / scale, inside ? box.width / 3 : .infinity)
        let nearY = min(abs(y - box.minY), abs(y - box.maxY)) <= min(18 / scale, inside ? box.height / 3 : .infinity)
        if nearX && nearY {
            let left = x < box.midX, top = y < box.midY
            let x0 = left ? min(box.maxX - 1, px) : box.minX
            let y0 = top ? min(box.maxY - 1, py) : box.minY
            let x1 = left ? box.maxX : max(box.minX + 1, px)
            let y1 = top ? box.maxY : max(box.minY + 1, py)
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        if inside {
            let dx = ((end.x - start.x) / scale).rounded()
            let dy = ((end.y - start.y) / scale).rounded()
            return CGRect(x: min(size.width - box.width, max(0, box.minX + dx)),
                          y: min(size.height - box.height, max(0, box.minY + dy)),
                          width: box.width, height: box.height)
        }
        let x0 = min(size.width - 1, max(0, min(x.rounded(), px)))
        let y0 = min(size.height - 1, max(0, min(y.rounded(), py)))
        let x1 = min(size.width, max(x0 + 1, max(x.rounded(), px)))
        let y1 = min(size.height, max(y0 + 1, max(y.rounded(), py)))
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

private struct CropOverlay: Shape {
    enum Layer { case shade, grid, border, corners }
    let box: CGRect
    let size: CGSize
    let layer: Layer

    func path(in rect: CGRect) -> Path {
        // Shape coordinates may be normalized against a different proposed
        // size. Keep the overlay and handles in the image's coordinate space.
        let xScale = rect.width / max(size.width, 0.001)
        let yScale = rect.height / max(size.height, 0.001)
        let box = CGRect(x: self.box.minX * xScale, y: self.box.minY * yScale,
                         width: self.box.width * xScale, height: self.box.height * yScale)
        var path = Path()
        switch layer {
        case .shade:
            path.addRect(CGRect(x: 0, y: 0, width: rect.width, height: box.minY))
            path.addRect(CGRect(x: 0, y: box.maxY, width: rect.width, height: max(0, rect.height - box.maxY)))
            path.addRect(CGRect(x: 0, y: box.minY, width: box.minX, height: box.height))
            path.addRect(CGRect(x: box.maxX, y: box.minY, width: max(0, rect.width - box.maxX), height: box.height))
        case .grid:
            for step in [CGFloat(1) / 3, CGFloat(2) / 3] {
                let x = box.minX + step * box.width, y = box.minY + step * box.height
                path.move(to: CGPoint(x: x, y: box.minY))
                path.addLine(to: CGPoint(x: x, y: box.maxY))
                path.move(to: CGPoint(x: box.minX, y: y))
                path.addLine(to: CGPoint(x: box.maxX, y: y))
            }
        case .border:
            path.addRect(box)
        case .corners:
            for x in [box.minX, box.maxX] {
                for y in [box.minY, box.maxY] {
                    path.addRect(CGRect(x: x - 5 * xScale, y: y - 5 * yScale,
                                        width: 10 * xScale, height: 10 * yScale))
                }
            }
        }
        return path
    }
}
#endif
