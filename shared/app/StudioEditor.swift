#if canImport(ShakerEditor) && canImport(ShakerRendering) && canImport(ShakerOffline)
import Foundation
import ShakerEditor
import ShakerGeometry
import ShakerRendering
import ShakerScene
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
import SwiftUI

/// The binding contains one source snapshot. A drag previews many values
/// locally and commits once, letting the host record one undo operation.
@MainActor struct StudioEditor: Editor {
    let editing: EditorBinding<StudioDocument>
    @State private var selection: String?
    @State private var camera: Camera?
    @State private var cache = MeshCache()
    @State private var scene: StudioEditorScene?
    @State private var draft: StudioDocument?
    @State private var drag: Drag?
    @State private var tool: TransformTool?
    @State private var pan = false
    @State private var axis = 0
    @State private var wire = false
    @State private var showContext = true
    @State private var contextHit: String?
    @State private var problem: String?

    private struct Projection: Equatable {
        let objects: [StudioDocument.Site]
        let context: StudioDocument.Companion?
    }

    private struct Drag {
        let origin: StudioDocument
        let camera: Camera
        let handle: Handle?
    }

    init(editing: EditorBinding<StudioDocument>) {
        self.editing = editing
    }

    var body: some View {
        let source = editing.wrappedValue
        let objects = draft?.objects ?? source.objects
        let context = showContext ? source.companion : nil
        VStack(alignment: .leading, spacing: 8) {
            if let selected = source.objects.first(where: { $0.id == (selection ?? source.siteID) }) ?? source.objects.first {
                GeometryReader { proxy in
                    let layout = StudioLayout(proxy.size)
                    VStack(spacing: 8) {
                        tools(selected, size: layout.viewport, compact: layout.compact)
                        if layout.stacked {
                            viewport(selected, size: layout.viewport)
                            inspector(source, selected: selected, compact: true)
                        } else {
                            HStack(spacing: 12) {
                                viewport(selected, size: layout.viewport)
                                inspector(source, selected: selected, compact: layout.compact)
                                    .frame(width: layout.inspectorWidth)
                            }
                        }
                    }
                    .onChange(of: [selected.id] + selected.fields.map(\.name)) { _, _ in
                        if let tool { choose(tool, selected) }
                    }
                }
            }
            if let problem { Text(problem).font(.caption).foregroundColor(.red) }
        }
        .padding(12)
        .task(id: Projection(objects: objects, context: context)) {
            problem = nil
            do {
                var reusable = cache
                do {
                    scene = try StudioEditorScene(objects, cache: &reusable, context: context)
                } catch where context != nil {
                    scene = try StudioEditorScene(objects, cache: &reusable)
                    problem = "The saved context could not be rendered within the Studio preview limits."
                }
                cache = reusable
            } catch {
                scene = nil
                problem = "This model could not be previewed. Check its dimensions and mesh size in Swift."
            }
        }
    }

    private var activeTool: String {
        if let tool { return tool.rawValue.capitalized + " " + ["X", "Y", "Z"][axis] }
        return pan ? "Pan" : "Orbit"
    }

    @ViewBuilder private func tools(_ object: StudioDocument.Site, size: Point2, compact: Bool) -> some View {
        if compact {
            HStack(spacing: 6) {
                Menu {
                    navigationModes(compact: true)
                    Divider()
                    transformModes(object, compact: true)
                } label: {
                    HStack(spacing: 4) {
                        Text(activeTool).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.accentColor.opacity(0.13)).cornerRadius(12)
                }
                .accessibilityLabel("Tool")
                .accessibilityValue(Text(activeTool))
                .accessibilityIdentifier("studio-tool")
                Menu { views(object, size: size, compact: true) } label: { icon("camera") }
                    .accessibilityLabel("Camera views")
                    .accessibilityIdentifier("studio-camera")
                Button { zoom(1.2, object, size) } label: { icon("minus") }
                    .accessibilityLabel("Zoom out")
                    .accessibilityIdentifier("studio-zoom-out")
                Button { zoom(0.8, object, size) } label: { icon("plus") }
                    .accessibilityLabel("Zoom in")
                    .accessibilityIdentifier("studio-zoom-in")
                Button { wire.toggle() } label: { icon("shippingbox", selected: wire) }
                    .keyboardShortcut("w", modifiers: [])
                    .accessibilityLabel("Wireframe")
                    .accessibilityValue(Text(wire ? "On" : "Off"))
                    .accessibilityAddTraits(wire ? .isSelected : [])
                    .accessibilityIdentifier("studio-wire")
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 440)
            .frame(height: 44)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    navigationModes(compact: false)
                    views(object, size: size, compact: false)
                    Button("−") { zoom(1.2, object, size) }.accessibilityLabel("Zoom out")
                    Button("+") { zoom(0.8, object, size) }.accessibilityLabel("Zoom in")
                    Button(wire ? "Solid" : "Wire") { wire.toggle() }.keyboardShortcut("w", modifiers: [])
                    Divider()
                    transformModes(object, compact: false)
                }
            }.frame(height: 34)
        }
    }

    private func icon(_ name: String, selected: Bool = false) -> some View {
        Image(systemName: name).font(.body.bold())
            .foregroundColor(selected ? .white : .primary)
            .frame(width: 44, height: 44)
            .background(selected ? Color.accentColor : Color.secondary.opacity(0.12)).cornerRadius(12)
    }

    @ViewBuilder private func views(_ object: StudioDocument.Site, size: Point2, compact: Bool) -> some View {
        command("Frame All", key: "a", compact: compact) {
            camera = scene?.frameAll(from: camera ?? Camera(), aspect: size.x / size.y)
        }
        command("Focus", key: "f", compact: compact) {
            camera = scene?.focus(object.id, from: camera ?? Camera(), aspect: size.x / size.y)
        }
        command("Home", key: "h", compact: compact) {
            camera = scene?.home(editing.wrappedValue.siteID, aspect: size.x / size.y)
        }
        command("Front", key: "1", compact: compact) {
            let front = Camera(eye: [0, 0, 1], target: .zero)
            camera = scene?.frameAll(from: front, aspect: size.x / size.y)
        }
    }

    @ViewBuilder private func command(_ name: String, key: KeyEquivalent, active: Bool = false, compact: Bool,
                                      enabled: Bool = true, perform: @escaping () -> Void) -> some View {
        let button = Button(action: perform) {
            if compact && active { Label(name, systemImage: "checkmark") }
            else { Text(name) }
        }
        if compact {
            // A menu lists only commands that apply. Isomer extracts plain
            // buttons from menus, so keep shortcuts on the desktop toolbar.
            if enabled { button }
        } else {
            button.keyboardShortcut(key, modifiers: [])
                .accessibilityAddTraits(active ? .isSelected : [])
                .disabled(!enabled || (!compact && active))
        }
    }

    @ViewBuilder private func navigationModes(compact: Bool) -> some View {
        command("Orbit", key: "o", active: tool == nil && !pan, compact: compact) { tool = nil; pan = false }
        command("Pan", key: "p", active: tool == nil && pan, compact: compact) { tool = nil; pan = true }
    }

    @ViewBuilder private func transformModes(_ object: StudioDocument.Site, compact: Bool) -> some View {
        command(compact ? "Move" : "Move G", key: "g", active: tool == .move,
                compact: compact, enabled: supports(.move, object)) { choose(.move, object) }
        command(compact ? "Rotate" : "Rotate R", key: "r", active: tool == .rotate,
                compact: compact, enabled: supports(.rotate, object)) { choose(.rotate, object) }
        command(compact ? "Scale" : "Scale S", key: "s", active: tool == .scale,
                compact: compact, enabled: supports(.scale, object)) { choose(.scale, object) }
        if compact { Divider() }
        ForEach(0..<3, id: \.self) { index in
            let applicable = tool.map { [$0] } ?? TransformTool.allCases
            let enabled = (!compact || tool != nil) && applicable.contains { object.transformField(tool: $0, axis: index) != nil }
            command(["X", "Y", "Z"][index], key: ["x", "y", "z"][index],
                    active: tool != nil && axis == index, compact: compact, enabled: enabled) { axis = index }
        }
    }

    private func supports(_ mode: TransformTool, _ object: StudioDocument.Site) -> Bool {
        (0...2).contains { object.transformField(tool: mode, axis: $0) != nil }
    }

    private func choose(_ next: TransformTool, _ object: StudioDocument.Site) {
        contextHit = nil
        guard supports(next, object) else { tool = nil; return }
        tool = next
        if object.transformField(tool: next, axis: axis) == nil,
           let enabled = (0...2).first(where: { object.transformField(tool: next, axis: $0) != nil }) {
            axis = enabled
        }
    }

    private func zoom(_ factor: Float, _ object: StudioDocument.Site, _ size: Point2) {
        let start = camera ?? scene?.home(object.id, aspect: size.x / size.y) ?? Camera()
        camera = start.dolly(factor)
    }

    @ViewBuilder private func viewport(_ object: StudioDocument.Site, size: Point2) -> some View {
        if let scene {
            let view = camera ?? scene.home(object.id, aspect: size.x / size.y)
            let handle = tool.flatMap { scene.handle(for: object.id, tool: $0, axis: axis, camera: view, viewport: size) }
            StudioEditorViewport(scene: scene, camera: view, size: size, selection: object.id,
                                 handle: handle, wire: wire || draft != nil || drag != nil)
                .frame(width: CGFloat(size.x), height: CGFloat(size.y))
                .task(id: scene.context) {
                    camera = scene.home(editing.wrappedValue.siteID, aspect: size.x / size.y)
                    contextHit = nil
                }
                .overlay(alignment: .topLeading) {
                    Text(status(object)).font(.caption).foregroundColor(.white)
                        .padding(7).background(Color.black.opacity(0.66)).cornerRadius(6).padding(8)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    navigate(event, finished: false, object: object, scene: scene, view: view, size: size, handle: handle)
                }.onEnded { event in
                    navigate(event, finished: true, object: object, scene: scene, view: view, size: size, handle: handle)
                })
        } else {
            ProgressView().frame(width: CGFloat(size.x), height: CGFloat(size.y))
        }
    }

    private func status(_ object: StudioDocument.Site) -> String {
        if showContext, let contextHit { return "Read-only context · " + contextHit }
        guard let tool else { return object.name + (pan ? "  ·  Pan" : "  ·  Orbit") }
        guard let field = object.transformField(tool: tool, axis: axis) else {
            return "This transform needs an editable field in Swift."
        }
        let value = draft?.change?.value ?? String(field.value)
        return "\(object.name)  ·  \(tool.rawValue.capitalized)  ·  \(field.name) \(value)"
    }

    private func navigate(_ event: DragGesture.Value, finished: Bool, object: StudioDocument.Site,
                          scene: StudioEditorScene, view: Camera, size: Point2, handle: Handle?) {
        let start = drag ?? Drag(origin: editing.wrappedValue, camera: view, handle: handle)
        let delta = Point2(Float(event.translation.width), Float(event.translation.height))
        if !finished { drag = start }
        defer {
            if finished { drag = nil; draft = nil }
        }
        if abs(delta.x) + abs(delta.y) < 3 {
            if finished {
                let location = Point2(Float(event.location.x), Float(event.location.y))
                contextHit = nil
                if let hit = try? scene.hit(location, camera: view, viewport: size) {
                    camera = view
                    switch hit {
                    case .editable(let id): selection = id
                    case .context(let path):
                        contextHit = path
                        tool = nil
                    }
                    problem = nil
                }
            }
            return
        }
        guard let tool else {
            camera = pan ? start.camera.pan(delta / size.y) : start.camera.orbit(delta / size.y)
            return
        }
        guard let field = object.transformField(tool: tool, axis: axis), let anchor = start.handle else { return }
        camera = start.camera
        let value: Double
        switch tool {
        case .move: value = Double(anchor.applying(delta).position[axis])
        case .rotate: value = field.value + Double(anchor.rotationDelta(delta))
        case .scale: value = Double(anchor.applying(delta).scale[axis])
        }
        update(start.origin, object.id, field, value, finished ? .commit : .preview)
    }

    private func inspector(_ source: StudioDocument, selected: StudioDocument.Site, compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 4 : 10) {
                Menu {
                    ForEach(source.objects) { object in
                        Button("\(object.name) · Line \(object.line)") {
                            selection = object.id
                            contextHit = nil
                            problem = nil
                        }
                    }
                } label: {
                    if compact {
                        HStack(spacing: 6) {
                            Text(selected.name).font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption)
                            Spacer()
                            Text("Line \(selected.line)").font(.caption).foregroundColor(.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    } else { Text(selected.name) }
                }
                .accessibilityLabel("Selected object")
                .accessibilityValue(Text(selected.name))
                .accessibilityIdentifier("studio-object")
                if !compact {
                    Text("\(selected.shape.capitalized) · Line \(selected.line)").font(.caption).foregroundColor(.secondary)
                }
                if let context = source.companion {
                    Button {
                        contextHit = nil
                        showContext.toggle()
                        camera = nil
                    } label: {
                        Text(showContext ? "Hide context" : "Show context")
                            .frame(minHeight: compact ? 44 : nil)
                    }
                    Text("\(context.instances.count) read-only parts from a saved pose. Wireframe shows them in orange.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Divider()
                ForEach(selected.fields) { field in
                    StudioParameter(source: source, field: field, compact: compact) { initial, value, action in
                        update(initial, selected.id, field, value, action)
                    }
                }
                Text("Static models only. Drag to navigate or transform. Select a surface to inspect it.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .id(selected.id)
        }
    }

    private func update(_ source: StudioDocument, _ id: String, _ field: StudioDocument.Field,
                        _ value: Double, _ action: StudioAdjustment) {
        let bounded = max(field.range.lowerBound, min(field.range.upperBound, value))
        let rounded = field.integer ? bounded.rounded() : (bounded * 1_000_000).rounded() / 1_000_000
        let amount = action == .exact ? bounded : rounded
        defer { if action != .preview { draft = nil } }
        guard source == editing.wrappedValue else {
            problem = "The source changed during this gesture. Try again."
            return
        }
        do {
            problem = nil
            guard amount != field.value else { draft = nil; return }
            let next = try source.setting(field.name, to: amount, on: id)
            if action == .preview { draft = next } else { editing.wrappedValue = next }
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct StudioLayout {
    let compact: Bool
    let stacked: Bool
    let viewport: Point2
    let inspectorWidth: CGFloat

    init(_ size: CGSize) {
        let short = size.height < 420 && size.width > size.height
        compact = size.width < 615 || short
        stacked = size.width < 615 && !(short && size.width >= 485)
        inspectorWidth = compact ? min(246, size.width * 0.42) : 216
        let width = size.width - (stacked ? 0 : inspectorWidth + 12)
        let room = size.height - (compact ? 52 : 42) - (stacked ? 8 : 0)
        // In portrait reserve space for three fields, but keep at least
        // half the remaining height for the viewport on shorter screens.
        let height = stacked ? room - min(328, room * 0.5) : room
        viewport = Point2(Float(max(1, width)), Float(max(1, height)))
    }
}

private enum StudioAdjustment { case preview, commit, exact }

private struct StudioParameter: View {
    let source: StudioDocument
    let field: StudioDocument.Field
    let compact: Bool
    let update: (StudioDocument, Double, StudioAdjustment) -> Void
    @State private var origin: StudioDocument?
    @State private var pending: Double?
    @State private var entry: String?

    private var title: String {
        var words = ""
        for char in field.name {
            if char.isUppercase && !words.isEmpty { words.append(" ") }
            words += words.isEmpty ? char.uppercased() : String(char)
        }
        return words
    }

    private var display: String {
        let value = pending ?? field.value
        if field.integer { return String(Int(value)) }
        return String(pending == nil ? value : (value * 1_000_000).rounded() / 1_000_000)
    }

    private var exactValue: Double? {
        guard let entry, let number = Double(entry), field.range.contains(number),
              !field.integer || number.rounded() == number else { return nil }
        return number
    }

    private var limits: ClosedRange<Double> {
        let radius: Double
        switch field.name {
        case "x", "y", "z": radius = 2
        case "rotationX", "rotationY", "rotationZ": radius = .pi
        case "red", "green", "blue", "roughness", "metallic": radius = 1
        default: radius = field.integer ? 128 : max(abs(field.value), 0.01)
        }
        return field.range.clamped(to: (field.value - radius)...(field.value + radius))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 2) {
            if compact {
                HStack {
                    Text(title).font(.subheadline)
                    Spacer()
                    Button {
                        entry = field.integer ? String(Int(field.value)) : String(field.value)
                        origin = source
                    } label: {
                        Text(display).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.12)).cornerRadius(8)
                            .frame(minWidth: 56, minHeight: 44)
                    }
                    .accessibilityLabel("Edit " + title)
                    .accessibilityValue(Text(display))
                    .accessibilityIdentifier("studio-value-" + field.name)
                }
            } else {
                HStack {
                    Text(field.name)
                    Spacer()
                    Text(display).monospacedDigit()
                }.font(.caption)
            }
            if entry != nil {
                preciseInput
            } else {
                slider
            }
        }
    }

    private var preciseInput: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(title, text: Binding(get: { entry ?? "" }, set: { entry = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
                .accessibilityIdentifier("studio-entry-" + field.name)
                .onSubmit { applyEntry() }
            if exactValue == nil {
                Text("Range \(String(field.range.lowerBound)) … \(String(field.range.upperBound))")
                    .font(.caption).foregroundColor(.secondary)
            }
            HStack {
                Button {
                    entry = nil
                    origin = nil
                } label: { Text("Cancel").frame(minWidth: 64, minHeight: 44) }
                Spacer()
                Button(action: applyEntry) { Text("Apply").frame(minWidth: 64, minHeight: 44) }
                    .disabled(exactValue == nil)
            }
        }
    }

    private func applyEntry() {
        guard let exactValue, let origin else { return }
        update(origin, exactValue, .exact)
        entry = nil
        self.origin = nil
    }

    private var slider: some View {
        Slider(value: Binding(get: { pending ?? field.value }, set: { value in
            if origin == nil { origin = source }
            pending = field.integer ? value.rounded() : value
            update(origin ?? source, value, .preview)
        }), in: limits) { tracking in
            if !tracking, let pending {
                update(origin ?? source, pending, .commit)
                self.pending = nil
                origin = nil
            }
        }
        .frame(minHeight: compact ? 44 : nil)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(display))
        .accessibilityIdentifier("studio-field-" + field.name)
        .accessibilityAdjustableAction { direction in
            let step = field.integer ? 1 : (limits.upperBound - limits.lowerBound) / 100
            switch direction {
            case .increment: update(source, field.value + step, .commit)
            case .decrement: update(source, field.value - step, .commit)
            @unknown default: break
            }
        }
    }
}
#endif
