#if os(WASI) || os(Android) || canImport(ShakerWorkspace)
import SwiftUI
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// Edits are expressed in terms of a declaration and field name. The
/// document owner performs revision checks, source rewrites and undo.
public struct EditableInspector: View {
    private let site: EditableSource.Site
    private let apply: (EditableSource.Edit, String) -> Void
    @State private var defaults = false

    public init(site: EditableSource.Site, apply: @escaping (EditableSource.Edit, String) -> Void) {
        self.site = site
        self.apply = apply
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(site.name).font(.headline)
            Picker("Values", selection: $defaults) {
                Text("Instance").tag(false)
                Text("Defaults").tag(true)
            }
            .pickerStyle(.segmented)
            Text(defaults ? "Affects every \(site.modelType) that inherits this value."
                          : "Overrides apply to this instance only.")
                .font(.caption).foregroundColor(.secondary)
            if site.fields.isEmpty {
                Text("No editable literals. Open the Swift source to edit this declaration.")
            }
            ForEach(site.fields) { field in
                Divider()
                EditableField(field: field, defaults: defaults) { apply($0, field.name) }
                    .id(site.id + (defaults ? ".defaults." : ".instance.") + field.name)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EditableField: View {
    let field: EditableSource.Field
    let defaults: Bool
    let apply: (EditableSource.Edit) -> Void
    @State private var draft: String?
    @State private var dragging = false

    private var source: String { defaults ? field.defaultValue : field.value }
    private var value: String { draft ?? source }
    private var label: String {
        if let label = field.label { return label }
        var result = ""
        for c in field.name {
            if c == "_" { result += " " }
            else {
                if c.isUppercase && result.last?.isLowercase == true { result += " " }
                result += result.isEmpty ? c.uppercased() : String(c)
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                if !defaults, field.overrideValue != nil {
                    Button("Reset") {
                        draft = nil
                        apply(.removeOverride)
                    }
                    .help("Remove this override and inherit the default")
                    .accessibilityLabel("Reset " + label)
                }
            }
            if field.kind == .boolean {
                Toggle(label, isOn: Binding(get: { source == "true" }, set: { commit(String($0)) }))
                    .labelsHidden()
            } else {
                HStack {
                    TextField(label, text: Binding(get: { value }, set: { draft = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commit(value) }
                    Button("Apply") { commit(value) }.disabled(value == source || dragging)
                }
                if let range = field.range, range.lowerBound < range.upperBound,
                   (range.upperBound - range.lowerBound).isFinite,
                   field.kind == .number || field.kind == .integer {
                    Slider(value: Binding(get: {
                        min(range.upperBound, max(range.lowerBound, Double(value) ?? range.lowerBound))
                    }, set: { draft = display($0, in: range) }), in: range, onEditingChanged: { editing in
                        dragging = editing
                        if !editing, let draft { commit(draft) }
                    })
                    .accessibilityLabel(label)
                }
            }
        }
        .onChange(of: source) { _, _ in draft = nil }
    }

    private func commit(_ value: String) {
        guard value != source else { draft = nil; return }
        apply(defaults ? .setDefault(value) : .setOverride(value))
    }

    private func display(_ number: Double, in range: ClosedRange<Double>) -> String {
        if field.kind == .integer, let integer = Int(exactly: number.rounded()) { return String(integer) }
        for scale in [100.0, 10_000, 1_000_000] where (range.upperBound - range.lowerBound) * scale >= 1_000 {
            let rounded = (number * scale).rounded() / scale
            if range.contains(rounded) { return String(rounded) }
        }
        return String(number)
    }
}
#endif
