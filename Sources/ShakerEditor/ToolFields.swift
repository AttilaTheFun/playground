#if canImport(SwiftUI)
import Foundation
import ShakerEditorDescription
import SwiftUI

/// The same inspector works with a locally linked tool or a tool's
/// validated list of portable parameters.
public struct ToolFields: View {
    private let fields: [ToolSetting]
    private let values: Binding<[String: String]>

    public init(fields: [ToolSetting], values: Binding<[String: String]>) {
        self.fields = fields
        self.values = values
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(fields) { field in
                ToolFieldRow(field: field, values: values)
            }
        }
    }
}

private struct ToolFieldRow: View {
    let field: ToolSetting
    let values: Binding<[String: String]>
    @State private var draft: String?

    private var value: String { values.wrappedValue[field.name] ?? field.defaultValue }

    private var sliderBounds: ClosedRange<Double>? {
        guard let low = field.minimum, let high = field.maximum, low < high else { return nil }
        if field.kind == .integer {
            // A fractional bound is legal. Offer only whole steps, and
            // keep the text field when Double cannot address every value.
            let limit = Double(1 << 53)
            guard low > -limit, high < limit, low.rounded(.up) < high.rounded(.down) else { return nil }
            return low.rounded(.up)...high.rounded(.down)
        }
        return low...high
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if field.kind == .bool {
                Toggle(field.label, isOn: Binding(get: { value == "true" }, set: { update(String($0)) }))
            } else if let bounds = sliderBounds {
                HStack {
                    Text(verbatim: field.label)
                    Spacer()
                    Text(verbatim: value).monospacedDigit()
                }
                let binding = Binding(get: { Double(value) ?? bounds.lowerBound }, set: { number in
                    if field.kind == .integer {
                        if let integer = Int64(exactly: number.rounded()) { update(String(integer)) }
                    } else {
                        update(String(number))
                    }
                })
                if field.kind == .integer {
                    Slider(value: binding, in: bounds, step: 1)
                        .accessibilityLabel(Text(verbatim: field.label))
                } else {
                    Slider(value: binding, in: bounds)
                        .accessibilityLabel(Text(verbatim: field.label))
                }
            } else {
                Text(verbatim: field.label)
                HStack {
                    TextField(field.label, text: Binding(get: { draft ?? value }, set: { draft = $0 }))
                        .onSubmit { if let draft { update(draft) } }
                    if let draft {
                        Button("Set") { update(draft) }.disabled(!field.accepts(draft))
                    }
                }
                if let draft, !field.accepts(draft) {
                    Text("Check this value.").font(.caption).foregroundColor(.red)
                }
            }
        }
    }

    private func update(_ value: String) {
        guard field.accepts(value) else { return }
        var next = values.wrappedValue
        next[field.name] = value
        values.wrappedValue = next
        draft = nil
    }
}

public extension Tool {
    /// Override body to present a custom SwiftUI or Metal interface.
    /// With @Editable, the default inspector edits a copy of the tool.
    @MainActor var body: some View { DefaultToolFields(tool: self) }
}

private struct DefaultToolFields<T: Tool>: View {
    let tool: T
    @Environment(\.toolContext) private var context
    @State private var problem: String?

    var body: some View {
        if let model = tool as? any EditableModel {
            inspector(model)
            if let problem { Text(verbatim: problem).foregroundColor(.red) }
        }
    }

    private func inspector<M: EditableModel>(_ model: M) -> AnyView {
        guard let configuration = context.configuration(for: T.self) as? Binding<M> else {
            return AnyView(EmptyView())
        }
        do {
            let fields = try M.toolSettings()
            let current = try model.toolValues()
            return AnyView(ToolFields(fields: fields, values: Binding(get: {
                (try? configuration.wrappedValue.toolValues()) ?? current
            }, set: { settings in
                do {
                    configuration.wrappedValue = try configuration.wrappedValue.configured(with: settings)
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                }
            })))
        } catch {
            return AnyView(Text(verbatim: error.localizedDescription).foregroundColor(.red))
        }
    }
}
#endif
