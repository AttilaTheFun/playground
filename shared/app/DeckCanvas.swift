#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ImageIO
import ShakerMedia
import SwiftUI

extension Color {
    static func slide(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255)
    }
}

private struct SlidePhoto: View {
    let data: Data
    let width: CGFloat
    let height: CGFloat
    let maximum: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.slidePictures) private var pictures
    @State private var result: Result?

    private struct Result {
        let data: Data
        let picture: SlidePicture?
    }

    var body: some View {
        let pixels = min(maximum, max(width, height)) * scale
        let request = SlidePictureRequest(data, pixels: pixels)
        ZStack {
            if let result, result.data == data {
                if let picture = result.picture {
                    #if os(WASI)
                    AsyncImage(url: picture.url) { image in
                        image.resizable()
                    } placeholder: {
                        Color.clear
                    }
                    .frame(width: width, height: height)
                    #else
                    Image(decorative: picture.image, scale: 1).resizable().frame(width: width, height: height)
                    #endif
                } else { Image(systemName: "photo.badge.exclamationmark") }
            }
        }
        .task(id: request) {
            let picture = await pictures?.picture(for: request)
            guard !Task.isCancelled else { return }
            result = Result(data: data, picture: picture)
        }
    }
}

private struct SlideRule: Shape {
    func path(in rect: CGRect) -> Path {
        var line = Path()
        line.move(to: CGPoint(x: rect.minX, y: rect.minY))
        line.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return line
    }
}

/// Each line already has the breaks and run positions used for print.
private struct SlideTextLayout: View {
    let spans: [OfficeTextLayout.Span]
    let thumbnail: Bool
    let scale: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(spans.indices, id: \.self) { index in
                SlideTextSpan(span: spans[index], scale: scale, thumbnail: thumbnail)
            }
        }
    }
}

/// A fallback font may be wider than the PDF typeface. Measure the whole
/// unwrapped run before scaling it so no words move to a hidden second line.
private struct SlideTextSpan: View {
    let span: OfficeTextLayout.Span
    let scale: CGFloat
    let thumbnail: Bool

    var body: some View {
        let run = span.run
        let width = max(0.1, CGFloat(span.width) * scale)
        let height = max(0.1, CGFloat(span.height) * scale)
        let label = Text(verbatim: run.text)
            .font(typeface(for: run))
            .bold(run.bold == true)
            .italic(run.italic == true)
            .underline(run.underline == true)
            .strikethrough(run.strike == true)
            .foregroundColor(Color.slide(run.color ?? 0))
        Group {
            if thumbnail {
                // A tiny fixed-size preview needs no measurement callback
                // per run. The full canvas still fits the actual glyphs.
                label.lineLimit(1).minimumScaleFactor(0.5)
            } else {
                // Use the intrinsic text size during layout itself. A newly opened
                // editor can have the same geometry as one that just closed, so it
                // cannot depend on a size-change notification to fit the first frame.
                label.hidden()
                    .overlay {
                        GeometryReader { proxy in
                            let size = proxy.size
                            let fit = min(1, width / max(0.1, size.width), height / max(0.1, size.height))
                            label.scaleEffect(fit)
                                .fixedSize()
                                .position(x: size.width * fit / 2, y: size.height / 2)
                        }
                    }
                    .fixedSize()
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(run.highlight.map(Color.slide) ?? Color.clear)
        .position(x: CGFloat(span.x) * scale + width / 2,
                  y: CGFloat(span.y) * scale + height / 2)
    }

    private func typeface(for run: TextRun) -> Font {
        let size = max(0.5, CGFloat(run.size ?? 12) * scale)
        let face: String
        switch run.font?.lowercased() {
        case "times new roman", "times", "times-roman", "serif": face = "Times New Roman"
        case "courier", "courier new", "monospace": face = "Courier New"
        default: face = "Arial"
        }
        return .custom(face, fixedSize: size)
    }
}

private struct SlideObjectView: View {
    let element: SlideElement
    let scale: CGFloat
    let maximum: CGFloat
    let thumbnail: Bool

    private var width: CGFloat { max(0.1, CGFloat(element.width) * scale) }
    private var height: CGFloat { max(0.1, CGFloat(element.height) * scale) }

    @ViewBuilder private var object: some View {
        let fill = (element.fill.map(Color.slide) ?? Color.clear).opacity(element.fillOpacity)
        let stroke = element.stroke.map(Color.slide) ?? Color.clear
        let weight = CGFloat(element.strokeWidth) * scale
        switch element.kind {
        case .image:
            if let data = element.image { SlidePhoto(data: data, width: width, height: height, maximum: maximum) }
        case .line:
            SlideRule().stroke(Color.slide(element.stroke ?? element.color), lineWidth: weight)
                .frame(width: width, height: height)
        case .ellipse:
            Ellipse().fill(fill).frame(width: width, height: height)
            if element.stroke != nil {
                Ellipse().stroke(stroke, lineWidth: weight).frame(width: width, height: height)
            }
        case .rectangle, .text:
            Rectangle().fill(fill).frame(width: width, height: height)
            if element.stroke != nil {
                Rectangle().stroke(stroke, lineWidth: weight).frame(width: width, height: height)
            }
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            object
            if !element.text.isEmpty, element.textWidth > 0, element.textHeight > 0 {
                // Span positions use the object origin. Clip just the text
                // rectangle before placing it back inside the painted frame.
                let left = CGFloat(element.textInsets.left) * scale
                let top = CGFloat(element.textInsets.top) * scale
                SlideTextLayout(spans: OfficeTextLayout(element).spans, thumbnail: thumbnail, scale: scale)
                    .offset(x: -left, y: -top)
                    .frame(width: CGFloat(element.textWidth) * scale, height: CGFloat(element.textHeight) * scale)
                    .clipped()
                    .offset(x: left, y: top)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: element.text))
            }
        }
        .frame(width: width, height: height)
        .rotationEffect(.degrees(element.rotation))
        .position(x: CGFloat(element.x + element.width * 0.5) * scale,
                  y: CGFloat(element.y + element.height * 0.5) * scale)
    }
}

/// Thumbnails, presentation and editing all draw from the same slide.
struct SlidePreview: View {
    let deck: Deck
    let slide: Slide
    var thumbnail: CGSize?
    var selected: Int?
    var select: ((Int?) -> Void)?
    var change: ((Int, SlideElement) -> Void)?

    private struct Drag {
        let original: Slide
        let index: Int
        let resize: Bool
        var value: SlideElement
    }
    @State private var drag: Drag?

    var body: some View {
        Group {
            if let thumbnail {
                canvas(in: thumbnail)
            } else {
                GeometryReader { proxy in canvas(in: proxy.size) }
            }
        }
        .onChange(of: slide) { _, _ in drag = nil }
    }

    private func canvas(in size: CGSize) -> some View {
        let scale = max(0.0001, min(size.width / CGFloat(deck.width), size.height / CGFloat(deck.height)))
        let canvas = artwork(scale)
            .frame(width: CGFloat(deck.width) * scale, height: CGFloat(deck.height) * scale)
            .clipped()
        return Group {
            if select != nil {
                canvas.contentShape(Rectangle())
                    .gesture(gesture(scale: Double(scale)))
                    .accessibilityIdentifier("deck-canvas")
            } else { canvas }
        }
        .frame(width: size.width, height: size.height)
    }

    private func artwork(_ scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.slide(slide.background)
            ForEach(slide.elements.indices, id: \.self) { index in
                SlideObjectView(element: display(index), scale: scale,
                                maximum: CGFloat(max(deck.width, deck.height)) * scale, thumbnail: thumbnail != nil)
            }
            if let selected, slide.elements.indices.contains(selected) {
                outline(display(selected), scale: scale)
            }
        }
    }

    private func display(_ index: Int) -> SlideElement {
        if let drag, drag.original == slide, drag.index == index { return drag.value }
        return slide.elements[index]
    }

    @ViewBuilder private func outline(_ item: SlideElement, scale: CGFloat) -> some View {
        let handle = item.point(u: 1, v: 1)
        Rectangle()
            .stroke(Color.accentColor, lineWidth: 2)
            .frame(width: max(2, CGFloat(item.width) * scale), height: max(2, CGFloat(item.height) * scale))
            .rotationEffect(.degrees(item.rotation))
            .position(x: CGFloat(item.x + item.width / 2) * scale, y: CGFloat(item.y + item.height / 2) * scale)
        Circle().fill(Color.white)
            .overlay { Circle().stroke(Color.accentColor, lineWidth: 2) }
            .frame(width: 12, height: 12)
            .position(x: CGFloat(handle.x) * scale, y: CGFloat(handle.y) * scale)
    }

    private func gesture(scale: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if drag == nil {
                    drag = begin(x: Double(value.startLocation.x) / scale, y: Double(value.startLocation.y) / scale,
                                 tolerance: 10 / scale)
                    select?(drag?.index)
                }
                if let current = drag, current.original == slide {
                    drag?.value = moved(current, by: value.translation, scale: scale)
                }
            }
            .onEnded { value in
                defer { drag = nil }
                guard let current = drag, current.original == slide else { return }
                let updated = moved(current, by: value.translation, scale: scale)
                if updated != slide.elements[current.index] { change?(current.index, updated) }
            }
    }

    private func begin(x: Double, y: Double, tolerance: Double) -> Drag? {
        if let selected, slide.elements.indices.contains(selected) {
            let item = slide.elements[selected]
            let handle = item.point(u: 1, v: 1)
            if hypot(handle.x - x, handle.y - y) < tolerance * 1.4 {
                return Drag(original: slide, index: selected, resize: true, value: item)
            }
        }
        for i in slide.elements.indices.reversed() {
            let item = slide.elements[i]
            if item.contains(x: x, y: y, tolerance: item.kind == .line ? tolerance : 0) {
                return Drag(original: slide, index: i, resize: false, value: item)
            }
        }
        return nil
    }

    private func moved(_ gesture: Drag, by delta: CGSize, scale: Double) -> SlideElement {
        var item = gesture.original.elements[gesture.index]
        guard hypot(delta.width, delta.height) > 2 else { return item }
        let dx = (Double(delta.width) / scale).rounded()
        let dy = (Double(delta.height) / scale).rounded()
        if gesture.resize { return item.resized(dx: dx, dy: dy) }
        let visible = min(12, item.width / 2, item.height / 2)
        item.x = max(visible - item.width, min(deck.width - visible, item.x + dx))
        item.y = max(visible - item.height, min(deck.height - visible, item.y + dy))
        return item
    }
}
#endif
