#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
@_spi(ShakerAnalysis) import ShakerMedia
import ShakerTools
import SwiftUI

/// A preview belongs to one exact recipe, including its resolved resources.
struct TraceResult: Sendable {
    let model: ImageRecipe
    let drawing: VectorImage

    @MainActor static func render(_ model: ImageRecipe) async throws -> (image: RGBImage, drawing: VectorImage?) {
        #if os(WASI)
        let input = model.isFrozen ? try model.flatten() : model
        if case .vector = input.source { return try await BrowserProjectHost.renderImage(input) }
        if input.effects.contains(where: { if case .trace = $0 { true } else { false } }) {
            return try await BrowserProjectHost.renderImage(input)
        }
        #endif
        return try await officeFileWork {
            let drawing = try model.vectorImage()
            return (try drawing?.render() ?? model.render(), drawing)
        }
    }
}

struct TraceRequest: Sendable, Equatable {
    let model: ImageRecipe
    let index: Int

    var settings: TraceSettings {
        if model.effects.indices.contains(index), case .trace(let value) = model.effects[index] { return value }
        return TraceSettings()
    }
}

@MainActor struct TraceEditor: View {
    let request: TraceRequest
    let editing: EditorBinding<ImageRecipe>
    let stage: (TraceResult) -> Void
    let close: () -> Void
    @State private var draft = LiveTrace()
    @State private var input: RGBImage?
    @State private var picture: SwiftUI.Image?
    @State private var revision = 0
    @State private var issue: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Live Trace").font(.headline)
                    Spacer()
                    Button("Cancel", action: close)
                }
                if let input, let picture {
                    ToolPanel(tool: $draft, input: input, revision: revision, process: Self.process) { image, drawing in
                        TraceComparison(image: image, picture: picture, drawing: drawing)
                    } onApply: { drawing in
                        apply(drawing)
                    }
                    Text("Apply keeps the original and adds an editable effect. Flatten the result to edit individual paths.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if issue == nil {
                    ProgressView()
                }
                if let issue { Text(verbatim: issue).foregroundStyle(.red) }
            }
            .padding()
        }
        .task(id: request) {
            input = nil
            picture = nil
            issue = nil
            do {
                draft = LiveTrace(settings: request.settings)
                let prefix = try request.model.beforeEffect(at: request.index)
                let image = try await TraceResult.render(prefix).image
                let source = try await image.previewPicture()
                try Task.checkCancellation()
                // Invalidate the old panel even if a resource was replaced
                // in place. Apply separately checks the full recipe below.
                var digest = Hasher()
                digest.combine(image.width)
                digest.combine(image.height)
                image.pixels.withUnsafeBytes { digest.combine(bytes: $0) }
                digest.combine(request.index)
                revision = digest.finalize()
                input = image
                picture = source
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    nonisolated private static let process: ToolPreview<LiveTrace>.Processor = { tool, input, progress in
        #if os(WASI)
        let drawing = try await BrowserProjectHost.traceImage(input, settings: tool.settings)
        try tool.settings.rememberTrace(drawing, for: input)
        return drawing
        #else
        return try await tool.preview(input: input, progress: progress)
        #endif
    }

    private func apply(_ drawing: VectorImage) {
        guard editing.wrappedValue == request.model else {
            issue = "The image changed. Reopen Live Trace."
            return
        }
        do {
            let next = try request.model.tracing(draft.settings, at: request.index)
            guard next != request.model else { close(); return }
            if request.index == next.effects.count - 1 {
                stage(TraceResult(model: next, drawing: drawing))
            }
            // Saving can be asynchronous. Let the committed model close the
            // panel so the old recipe never starts a new render during a save.
            editing.wrappedValue = next
        } catch { issue = error.localizedDescription }
    }
}

private struct TraceComparison: View {
    let image: RGBImage
    let picture: SwiftUI.Image
    let drawing: VectorImage?
    @State private var mode = 0

    var body: some View {
        VStack(spacing: 12) {
            Picker("Preview", selection: $mode) {
                Text("Compare").tag(0)
                Text("Original").tag(1)
                Text("Trace").tag(2)
                Text("Outlines").tag(3)
            }.labelsHidden().pickerStyle(.segmented)
            pictures
        }
    }

    private var pictures: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, height = proxy.size.height
            if mode != 0 {
                frame(original: mode == 1, width: width, height: height)
            } else if width >= 560 {
                HStack(spacing: 12) {
                    frame(original: true, width: (width - 12) / 2, height: height)
                    frame(original: false, width: (width - 12) / 2, height: height)
                }
            } else {
                VStack(spacing: 8) {
                    frame(original: true, width: width, height: (height - 8) / 2)
                    frame(original: false, width: width, height: (height - 8) / 2)
                }
            }
        }
        .frame(height: 288)
    }

    private func frame(original: Bool, width: CGFloat, height: CGFloat) -> some View {
        let scale = image.previewScale(in: CGSize(width: width, height: height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        return ZStack {
            if original { picture.resizable().frame(width: w, height: h) }
            else if let drawing {
                TraceDrawing(drawing: drawing, outlines: mode == 3).frame(width: w, height: h)
            }
        }
        .frame(width: w, height: h)
        .background(Color.white)
        .frame(width: width, height: height)
        .background(Color.secondary.opacity(0.08))
        .accessibilityLabel(original ? "Original image" : "Traced image")
        .accessibilityIdentifier(original ? "trace-original" : "trace-output")
    }
}

/// A new trace is a partition of the image. Group its disjoint regions by
/// color so the preview needs at most sixteen fills even for detailed artwork.
private struct TraceDrawing: View {
    let drawing: VectorImage
    let outlines: Bool

    var body: some View {
        let groups = Dictionary(grouping: drawing.paths, by: \.fill)
        return ZStack {
            ForEach(groups.keys.sorted(), id: \.self) { fill in
                let shape = TraceOutline(width: drawing.width, height: drawing.height,
                                         paths: groups[fill] ?? [])
                if outlines { shape.stroke(Color.black, lineWidth: 1) }
                else { shape.fill(traceColor(fill), style: FillStyle(eoFill: true)) }
            }
        }
    }
}

func traceColor(_ rgb: UInt32) -> Color {
    Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}

struct TraceOutline: Shape {
    let width: Int
    let height: Int
    let paths: [VectorPath]

    func path(in rect: CGRect) -> Path {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * CGFloat(x) / CGFloat(width),
                    y: rect.minY + rect.height * CGFloat(y) / CGFloat(height))
        }
        var output = Path()
        for path in paths {
            for command in path.commands {
                switch command {
                case .move(let x, let y): output.move(to: point(x, y))
                case .line(let x, let y): output.addLine(to: point(x, y))
                case .quad(let cx, let cy, let x, let y):
                    output.addQuadCurve(to: point(x, y), control: point(cx, cy))
                case .close: output.closeSubpath()
                }
            }
        }
        return output
    }
}
#endif
