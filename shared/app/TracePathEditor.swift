#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

/// Edit a flattened drawing. Each completed drag, coordinate or color change
/// updates the ordinary source binding once, like any other inspector edit.
@MainActor struct TracePathEditor: View {
    let model: ImageRecipe
    let drawing: VectorImage
    let editing: EditorBinding<ImageRecipe>
    let close: () -> Void
    @State private var selected = VectorHandle(path: 0, command: 0)
    @State private var pendingColor: String?
    @State private var issue: String?

    private var handle: VectorHandle {
        selected.position(in: drawing) != nil ? selected : VectorHandle(path: 0, command: 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Edit Paths").font(.headline)
                    Spacer()
                    Button("Back to Image", action: close)
                }
                if let position = handle.position(in: drawing) {
                    TracePathCanvas(drawing: drawing, selected: Binding(
                        get: { handle }, set: { selected = $0 }
                    ), move: move)
                    Text("Tap near an anchor or curve control to select it. Drag to move it.")
                        .font(.caption).foregroundStyle(.secondary)
                    controls(drawing.paths[handle.path], point: position)
                } else { Text("This drawing has no paths.") }
                if let issue { Text(verbatim: issue).foregroundStyle(.red) }
            }
            .padding()
        }
        .onChange(of: selected) { _, _ in pendingColor = nil }
        .onChange(of: model) { _, _ in pendingColor = nil }
    }

    @ViewBuilder private func controls(_ path: VectorPath, point: SIMD2<Double>) -> some View {
        let handles = path.commands.indices.flatMap { i -> [VectorHandle] in
            guard path.commands[i].point != nil else { return [] }
            var values = [VectorHandle(path: handle.path, command: i)]
            if path.commands[i].controlPoint != nil {
                values.append(VectorHandle(path: handle.path, command: i, control: true))
            }
            return values
        }
        let index = handles.firstIndex(of: handle) ?? 0
        step("Path", handle.path, drawing.paths.count) { selected = VectorHandle(path: $0, command: 0) }
        fill(path.fill)
        Divider()
        step(handle.control ? "Control" : "Anchor", index, handles.count) { selected = handles[$0] }
        MediaSlider("X", point.x, 0...Double(drawing.width)) { move(handle, [$0, point.y]) }
        MediaSlider("Y", point.y, 0...Double(drawing.height)) { move(handle, [point.x, $0]) }
    }

    private func step(_ title: String, _ index: Int, _ count: Int, _ set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text("\(title) \(index + 1) of \(count)").monospacedDigit()
            Spacer()
            Button { if index > 0 { set(index - 1) } } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 36).contentShape(Rectangle())
            }.disabled(index == 0).accessibilityLabel("Previous \(title)")
            Button { if index + 1 < count { set(index + 1) } } label: {
                Image(systemName: "chevron.right").frame(width: 40, height: 36).contentShape(Rectangle())
            }.disabled(index + 1 >= count).accessibilityLabel("Next \(title)")
        }
    }

    private func fill(_ rgb: UInt32) -> some View {
        let hex = String(("000000" + String(rgb, radix: 16, uppercase: true)).suffix(6))
        let value = pendingColor ?? hex
        let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
        let color = digits.utf8.count == 6 && digits.allSatisfy(\.isHexDigit) ? UInt32(digits, radix: 16) : nil
        return HStack {
            Menu("Fill") {
                Button("Black") { recolor(0) }
                Button("White") { recolor(0xFFFFFF) }
                Button("Coral") { recolor(0xFD685A) }
                Button("Gold") { recolor(0xF9B943) }
                Button("Teal") { recolor(0x048689) }
                Button("Indigo") { recolor(0x4B51C5) }
            }
            Circle().fill(traceColor(color ?? rgb)).frame(width: 20, height: 20)
            TextField("RRGGBB", text: Binding(get: { value }, set: { pendingColor = $0 }))
                .textFieldStyle(.roundedBorder).accessibilityLabel("Fill in hexadecimal")
            Button("Set Fill") { if let color { recolor(color) } }.disabled(color == nil || color == rgb)
        }
    }

    private func recolor(_ color: UInt32) {
        guard drawing.paths.indices.contains(handle.path) else { return }
        var updated = drawing
        updated.paths[handle.path].fill = color
        pendingColor = nil
        commit(updated)
    }

    private func move(_ handle: VectorHandle, _ point: SIMD2<Double>) {
        do { commit(try drawing.moving(handle, to: point)) }
        catch { issue = error.localizedDescription }
    }

    private func commit(_ updated: VectorImage) {
        guard editing.wrappedValue == model else {
            issue = "The drawing changed. Try the edit again."
            return
        }
        do {
            if updated != drawing { editing.wrappedValue = try model.replacing(source: .vector(updated)) }
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct TracePathCanvas: View {
    let drawing: VectorImage
    @Binding var selected: VectorHandle
    let move: (VectorHandle, SIMD2<Double>) -> Void
    @State private var picture: SwiftUI.Image?
    @State private var issue: String?
    @GestureState private var drag: Drag?

    private struct Drag {
        let drawing: VectorImage
        let handle: VectorHandle
        let origin: SIMD2<Double>
        let movable: Bool
        var point: SIMD2<Double>
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = max(0.001, min(proxy.size.width / CGFloat(drawing.width),
                                       proxy.size.height / CGFloat(drawing.height)))
            let size = CGSize(width: CGFloat(drawing.width) * scale, height: CGFloat(drawing.height) * scale)
            ZStack {
                if let picture {
                    picture.resizable().frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }
                else if issue == nil { ProgressView() }
                let preview = drag.flatMap { $0.drawing == drawing ? $0 : nil }
                let active = preview?.handle ?? selected
                if drawing.paths.indices.contains(active.path) {
                    let path = provisionalPath(drawing.paths[active.path], drag: preview)
                    let outline = TraceOutline(width: drawing.width, height: drawing.height, paths: [path])
                    outline.stroke(Color.white, lineWidth: 3)
                    outline.stroke(Color.blue, lineWidth: 1.5)
                    TraceMarkers(path: path, selected: active, size: size, scale: scale, active: false)
                        .fill(Color.blue)
                    TraceMarkers(path: path, selected: active, size: size, scale: scale, active: true)
                        .fill(Color.orange)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { event, state, _ in
                    if state == nil { state = begin(event, scale: scale) }
                    if let current = state, current.movable {
                        state?.point = point(for: current, event: event, scale: scale)
                    }
                }
                .onEnded { event in
                    // A cancelled touch resets the preview without committing
                    // either the provisional selection or a source edit.
                    guard let current = drag ?? begin(event, scale: scale), current.drawing == drawing else { return }
                    selected = current.handle
                    guard current.movable else { return }
                    let position = point(for: current, event: event, scale: scale)
                    if position != current.origin { move(current.handle, position) }
                })
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 320)
        .background(Color.secondary.opacity(0.08))
        .task(id: drawing) {
            do {
                let image = try await TraceResult.render(ImageRecipe(source: .vector(drawing))).image
                let next = try await image.previewPicture()
                try Task.checkCancellation()
                picture = next
                issue = nil
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription; picture = nil }
            }
        }
        if let issue { Text(verbatim: issue).foregroundStyle(.red) }
    }

    private func begin(_ event: DragGesture.Value, scale: CGFloat) -> Drag? {
        let start = SIMD2(Double(event.startLocation.x / scale), Double(event.startLocation.y / scale))
        guard let handle = drawing.nearestHandle(to: start, preferring: selected),
              let origin = handle.position(in: drawing) else { return nil }
        let d = (origin - start) * Double(scale)
        return Drag(drawing: drawing, handle: handle, origin: origin, movable: d.x * d.x + d.y * d.y <= 22 * 22,
                    point: origin)
    }

    private func point(for drag: Drag, event: DragGesture.Value, scale: CGFloat) -> SIMD2<Double> {
        func bounded(_ value: Double, _ limit: Int) -> Double {
            min(Double(limit), max(0, (value * 64).rounded() / 64))
        }
        let delta = event.translation
        guard abs(delta.width) + abs(delta.height) > 1 else { return drag.origin }
        return [bounded(drag.origin.x + Double(delta.width / scale), drawing.width),
                bounded(drag.origin.y + Double(delta.height / scale), drawing.height)]
    }

    private func provisionalPath(_ path: VectorPath, drag: Drag?) -> VectorPath {
        guard let drag, drag.movable else { return path }
        let slice = VectorImage(width: drawing.width, height: drawing.height, paths: [path])
        let handle = VectorHandle(path: 0, command: drag.handle.command, control: drag.handle.control)
        return (try? slice.moving(handle, to: drag.point).paths.first) ?? path
    }
}

private struct TraceMarkers: Shape {
    let path: VectorPath
    let selected: VectorHandle
    let size: CGSize
    let scale: CGFloat
    let active: Bool

    func path(in rect: CGRect) -> Path {
        var result = Path()
        // Draw nearby handles on dense paths. Hit testing still covers every point.
        let radius = active ? 0 : 64
        let lower = max(0, selected.command - radius), upper = min(path.commands.count, selected.command + radius + 1)
        guard upper > lower else { return result }
        let sx = rect.width / size.width, sy = rect.height / size.height
        for i in lower..<upper {
            let command = path.commands[i]
            for control in [false, true] where active == (i == selected.command && selected.control == control) {
                guard let p = control ? command.controlPoint : command.point else { continue }
                let r: CGFloat = active ? 6 : 3
                let box = CGRect(x: (CGFloat(p.x) * scale - r) * sx, y: (CGFloat(p.y) * scale - r) * sy,
                                 width: 2 * r * sx, height: 2 * r * sy)
                if control { result.addEllipse(in: box) }
                else { result.addRect(box) }
            }
        }
        return result
    }
}
#endif
