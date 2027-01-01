#if canImport(ShakerEditor) && canImport(ShakerMedia)
import ShakerEditor
import ShakerMedia
import SwiftUI

/// Preview a drag or a typed measurement locally. Release or Apply hands
/// one validated change to the host's source binding and undo history.
@MainActor struct FabricationEditor: Editor {
    private typealias Dimension = FabricationDesign.Dimension

    private struct Draft {
        let source: FabricationDesign
        let field: Dimension
        let text: String
        let dragging: Bool

        var values: [String: String] {
            var next = source.values
            next[field.rawValue] = text
            return next
        }
    }

    private let editing: EditorBinding<FabricationDesign>
    @State private var draft: Draft?
    @State private var plan = false
    @State private var angle = 32.0

    init(editing: EditorBinding<FabricationDesign>) { self.editing = editing }

    var body: some View {
        let source = editing.wrappedValue
        let pending = draft?.source == source ? draft : nil
        let plate = pending.flatMap { FabricationDesign(values: $0.values) } ?? source
        GeometryReader { proxy in
            let size = proxy.size
            if size.width >= 670, size.height >= 350 {
                HStack(spacing: 16) {
                    preview(plate)
                    ScrollView { controls(source, pending) }
                        .frame(width: min(350, size.width * 0.43))
                }
            } else if size.height >= 470 {
                VStack(spacing: 10) {
                    preview(plate).frame(height: min(370, size.height * 0.54))
                    ScrollView { controls(source, pending) }
                }
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        preview(plate).frame(height: 295)
                        controls(source, pending)
                    }
                }
            }
        }
        .padding(12)
        .onChange(of: source) { _, _ in draft = nil }
    }

    private func preview(_ plate: FabricationDesign) -> some View {
        VStack(spacing: 8) {
            Picker("Projection", selection: $plan) {
                Text("3D").tag(false)
                Text("Plan (mm)").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("fabrication-projection")
            FabricationDrawing(plate: plate, plan: plan, angle: angle)
            if !plan {
                HStack {
                    Text("Rotate").font(.caption)
                    Slider(value: $angle, in: 5...85)
                        .accessibilityLabel("View angle")
                        .accessibilityValue(Text("\(Int(angle.rounded())) degrees"))
                    Text("\(Int(angle.rounded()))°").font(.caption).monospacedDigit()
                }
            }
            Text(summary(plate)).font(.caption).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func summary(_ plate: FabricationDesign) -> String {
        let volume = fabricationNumber(plate.volume / 1_000)
        let thickness = fabricationNumber(plate[.thickness])
        let radius = fabricationNumber(plate[.cornerRadius])
        let stock = "R\(radius) · \(thickness) mm thick · \(volume) cm³"
        if plate.holeCenters.isEmpty { return "Solid plate · " + stock }
        let inset = plate[.holeInset] * 2
        let pitch = fabricationNumber(plate[.width] - inset) + " × " + fabricationNumber(plate[.height] - inset)
        return "4 × Ø\(fabricationNumber(plate[.holeDiameter])) mm · \(pitch) mm centres\n" + stock
    }

    private func controls(_ source: FabricationDesign, _ pending: Draft?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dimensions (mm)").font(.headline)
            ForEach(Dimension.allCases, id: \.self) { field in
                let current = pending?.field == field ? pending : nil
                control(field, source, current)
                if field == .cornerRadius { Divider() }
            }
            Text("Inset is measured from each edge to the hole centre. Set diameter to zero for a solid face.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(4)
    }

    private func control(_ field: Dimension, _ source: FabricationDesign, _ pending: Draft?) -> some View {
        let label = field.label + " (mm)"
        let text = pending?.text ?? source.values[field.rawValue] ?? ""
        let problem = pending.flatMap { FabricationDesign.validationMessage(for: $0.values) }
        let shown = Double(text).flatMap { field.range.contains($0) ? $0 : nil } ?? source[field]
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(field.label).font(.subheadline)
                Spacer()
                TextField(label, text: Binding(get: { text }, set: { value in
                    draft = Draft(source: source, field: field, text: value, dragging: false)
                }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .onSubmit { commit(field) }
                .accessibilityLabel(label)
                .accessibilityIdentifier("fabrication-" + field.rawValue)
            }
            Slider(value: Binding(get: { shown }, set: { value in
                let rounded = (value * 10).rounded() / 10
                draft = Draft(source: source, field: field, text: String(rounded), dragging: true)
            }), in: field.range) { dragging in
                if !dragging { commit(field) }
            }
            .accessibilityLabel(label)
            .accessibilityValue(Text("\(text) mm"))
            .accessibilityIdentifier("fabrication-slider-" + field.rawValue)
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let pending, !pending.dragging {
                HStack {
                    Button("Apply") { commit(field) }.disabled(problem != nil)
                    Button("Cancel") { draft = nil }
                }
            }
        }
    }

    private func commit(_ field: Dimension) {
        guard let draft, draft.field == field, editing.wrappedValue == draft.source else { return }
        guard let plate = FabricationDesign(values: draft.values) else {
            self.draft = Draft(source: draft.source, field: field, text: draft.text, dragging: false)
            return
        }
        self.draft = nil
        guard plate[field] != draft.source[field] else { return }
        // Text fields also accept shorthand such as ".5". Commit a Swift
        // literal and keep every other field's original spelling.
        var values = draft.source.values
        values[field.rawValue] = String(plate[field])
        if let next = FabricationDesign(values: values) { editing.wrappedValue = next }
    }
}

func fabricationNumber(_ value: Double) -> String {
    let rounded = (value * 1_000).rounded() / 1_000
    return Int(exactly: rounded).map(String.init) ?? String(rounded)
}
#endif
