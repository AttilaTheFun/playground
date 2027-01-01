#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

/// Every gesture operates on one draft and produces at most one source
/// edit. Selection, view mode and incomplete text never enter the binding.
@MainActor struct CircuitEditor: Editor {
    let editing: EditorBinding<CircuitDesign>
    @State private var physical = true
    @State private var part: CircuitDesign.Part = .resistor
    @State private var tab = 0
    @State private var start: CircuitDesign?
    @State private var draft: CircuitDesign?

    init(editing: EditorBinding<CircuitDesign>) { self.editing = editing }

    private var design: CircuitDesign { draft ?? editing.wrappedValue }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 710
            let small = proxy.size.height < 425
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    toggle("Schematic", !physical) { physical = false }
                    toggle("PCB", physical) { physical = true }
                    Spacer()
                    Text("\(Int(design.width)) × \(Int(design.height)) mm")
                        .font(.caption).foregroundColor(.secondary)
                }
                if wide {
                    HStack(alignment: .top, spacing: 16) {
                        display
                        inspector.frame(width: 288)
                    }
                } else if small {
                    ScrollView {
                        VStack(spacing: 12) {
                            display.frame(height: 260)
                            controls
                        }
                    }
                } else {
                    display.frame(height: min(proxy.size.height * 0.45, proxy.size.width * 0.65 + 66))
                    inspector
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .padding(12)
        .onChange(of: editing.wrappedValue) { _, _ in draft = nil }
    }

    private var display: some View {
        VStack(alignment: .leading, spacing: 9) {
            CircuitDrawing(board: design, physical: physical, selected: part) { selected, x, y, ended in
                part = selected
                tab = 0
                if physical {
                    let original = start ?? editing.wrappedValue
                    if start == nil { start = original }
                    if let next = original.moving(selected, x: x, y: y), editing.wrappedValue == original {
                        if ended { commit(next) } else { draft = next }
                    }
                }
                if ended { start = nil; draft = nil }
            }
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 5) {
                        Circle().fill(CircuitDrawing.tints[index]).frame(width: 10, height: 10)
                        Text(design.traces[index].name).lineLimit(1)
                    }
                }
            }.font(.caption.bold())
            if let first = design.issues.first {
                Text(first).font(.caption).foregroundColor(.orange)
            } else {
                Text(physical ? "Drag to move a part in 1 mm steps." : "Select a symbol to edit its part.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    private var inspector: some View {
        ScrollView { controls }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                toggle("Parts", tab == 0) { tab = 0 }
                toggle("Board", tab == 1) { tab = 1 }
                toggle("Nets", tab == 2) { tab = 2 }
            }
            if tab == 0 {
                HStack(spacing: 6) {
                    ForEach(CircuitDesign.Part.allCases, id: \.rawValue) { item in
                        toggle(item.rawValue, item == part) { part = item }
                    }
                }
                HStack {
                    Text(part.title).font(.headline)
                    Spacer()
                    Text(design.component(part).value).foregroundColor(.secondary)
                }
                adjustment(part.xField, "X", "mm")
                adjustment(part.yField, "Y", "mm")
                if part == .resistor {
                    adjustment("ohms", "Resistance", "Ω", step: 10)
                } else if part == .led {
                    HStack(spacing: 5) {
                        ForEach(CircuitDesign.colors, id: \.self) { color in
                            toggle(color, color == design.color) {
                                if let next = design.changing("color", to: color) { commit(next) }
                            }
                        }
                    }
                }
                Divider()
                Text("Connections").font(.subheadline.bold())
                ForEach(0..<3, id: \.self) { index in
                    let trace = design.traces[index]
                    if trace.from.hasPrefix(part.rawValue) || trace.to.hasPrefix(part.rawValue) {
                        HStack(spacing: 6) {
                            Circle().fill(CircuitDrawing.tints[index]).frame(width: 10, height: 10)
                            Text(trace.name).lineLimit(1)
                            Spacer()
                            Text("\(trace.from) → \(trace.to)").foregroundColor(.secondary)
                        }.font(.caption)
                    }
                }
            } else if tab == 1 {
                adjustment("width", "Width", "mm")
                adjustment("height", "Height", "mm")
                adjustment("traceMicrons", "Trace width", "µm", step: 50)
                adjustment("returnY", "Return track Y", "mm")
            } else {
                ForEach(0..<3, id: \.self) { index in
                    let trace = design.traces[index]
                    CircuitNetField(editing: editing, key: ["signal", "drive", "ground"][index],
                                    trace: trace, tint: CircuitDrawing.tints[index])
                }
            }
            Divider()
            if design.issues.isEmpty {
                Text("Clearance checks passed").font(.subheadline.bold())
            } else {
                ForEach(design.issues, id: \.self) { issue in
                    Text(issue).font(.subheadline).foregroundColor(.orange)
                }
            }
            Text("Geometry only. This layout has no electrical or manufacturing validation.")
                .font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ label: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundColor(active ? .white : .primary)
                .padding(.horizontal, 8).frame(minHeight: 36)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.13)).cornerRadius(8)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(active ? "Selected" : ""))
    }

    @ViewBuilder private func adjustment(_ key: String, _ label: String, _ unit: String, step: Int = 1) -> some View {
        if let raw = design.values[key], let value = Int(raw), let range = CircuitDesign.range(for: key) {
            VStack(spacing: 3) {
                HStack {
                    Text(label)
                    Spacer()
                    Text("\(value) \(unit)").monospacedDigit()
                }.font(.subheadline)
                HStack(spacing: 8) {
                    Button("−") { change(key, value - step) }.disabled(value <= range.lowerBound)
                        .accessibilityLabel("Decrease " + label)
                    Slider(value: Binding(get: { Double(value) }, set: { value in
                        let snapped = Int((value / Double(step)).rounded()) * step
                        if start == nil { start = editing.wrappedValue }
                        if let start, start == editing.wrappedValue {
                            draft = start.changing(key, to: String(snapped))
                        }
                    }), in: Double(range.lowerBound)...Double(range.upperBound), onEditingChanged: { active in
                        if active {
                            if start == nil { start = editing.wrappedValue }
                        } else {
                            if start == editing.wrappedValue, let draft { commit(draft) }
                            start = nil
                            draft = nil
                        }
                    }).accessibilityLabel(label)
                    Button("+") { change(key, value + step) }.disabled(value >= range.upperBound)
                        .accessibilityLabel("Increase " + label)
                }
            }
        }
    }

    private func change(_ key: String, _ value: Int) {
        guard let range = CircuitDesign.range(for: key),
              let next = design.changing(key, to: String(max(range.lowerBound, min(range.upperBound, value))))
        else { return }
        commit(next)
    }

    private func commit(_ next: CircuitDesign) {
        if next != editing.wrappedValue { editing.wrappedValue = next }
    }
}

private struct CircuitNetField: View {
    let editing: EditorBinding<CircuitDesign>
    let key: String
    let trace: CircuitDesign.Trace
    let tint: Color
    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(tint).frame(width: 10, height: 10)
                Text("\(trace.from) → \(trace.to)").font(.subheadline.bold())
                Spacer()
                Text(String(trace.length) + " mm").font(.caption)
            }
            HStack {
                TextField("Net name", text: Binding(get: { text ?? trace.name }, set: { text = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { apply() }
                Button("Apply") { apply() }.disabled((text ?? trace.name) == trace.name)
            }
            if let text, editing.wrappedValue.changing(key, to: text) == nil {
                Text("Use 1–16 letters, digits, _ or - starting with a letter.").font(.caption)
            }
        }
        .onChange(of: editing.wrappedValue) { _, _ in text = nil }
    }

    private func apply() {
        if let text, editing.wrappedValue.values[key] == trace.name, text != trace.name,
           let next = editing.wrappedValue.changing(key, to: text) {
            editing.wrappedValue = next
            self.text = nil
        }
    }
}
#endif
