import ShakerEditor
import ShakerMedia
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Convert a raster into independent, editable paths. The same settings can
/// be kept live in an ImageRecipe or applied directly without an editor.
public nonisolated struct LiveTrace: Tool, EditableModel, Sendable {
    public var settings: TraceSettings

    public init(settings: TraceSettings = .init()) {
        self.settings = settings
    }

    public static var editableFields: [any EditableField<Self>] {
        [
            EditableProperty("threshold", keyPath: \Self.settings.threshold, defaultValue: 0.5,
                             range: 0...1, label: "Ink threshold"),
            EditableProperty("smoothing", keyPath: \Self.settings.smoothing, defaultValue: 0.5,
                             range: 0...1, label: "Smoothing"),
            EditableProperty("colors", keyPath: \Self.settings.colors, defaultValue: 1,
                             range: 1...16, label: "Colors (1 for ink)"),
            EditableProperty("minimumArea", keyPath: \Self.settings.minimumArea, defaultValue: 4,
                             range: 0...65_536, label: "Minimum area in pixels")
        ]
    }

    public func process(input: RGBImage) async throws -> VectorImage {
        try settings.trace(input, progress: ToolProgress.report)
    }

    #if canImport(SwiftUI)
    @MainActor public var body: some View { TraceOptions() }
    #endif
}

#if canImport(SwiftUI)
private struct TraceOptions: View {
    @Environment(\.toolContext) private var context
    @State private var lastColors = 8

    var body: some View {
        if let draft = context.configuration(for: LiveTrace.self) {
            controls(draft.settings)
        }
    }

    private func controls(_ settings: Binding<TraceSettings>) -> some View {
        let current = settings.wrappedValue
        let color = Binding(get: { settings.wrappedValue.colors > 1 }, set: { enabled in
            if !enabled { lastColors = max(2, settings.wrappedValue.colors) }
            settings.wrappedValue.colors = enabled ? lastColors : 1
        })
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Mode", selection: color) {
                Text("Ink").tag(false)
                Text("Color").tag(true)
            }.pickerStyle(.segmented)
            if current.colors == 1 {
                percent("Ink threshold", settings.threshold)
                Text("Lighter pixels become transparent.").font(.caption)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Colors")
                        Spacer()
                        Text("\(current.colors)").monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(settings.wrappedValue.colors) },
                                          set: { settings.wrappedValue.colors = Int($0.rounded()) }),
                           in: 2...16, step: 1)
                        .accessibilityLabel("Colors")
                }
            }
            percent("Smoothing", settings.smoothing)
            HStack {
                Text("Minimum area")
                Spacer()
                Picker("Minimum area", selection: settings.minimumArea) {
                    ForEach(areas(current.minimumArea), id: \.self) { area in
                        if area == 0 { Text("Keep every pixel").tag(area) }
                        else { Text("\(area) px").tag(area) }
                    }
                }.labelsHidden()
            }
            if let output = context.output(for: LiveTrace.self) {
                if output.paths.isEmpty {
                    Text("No shapes found. Try raising the threshold or lowering the minimum area.")
                } else {
                    let nodes = output.paths.reduce(0) { $0 + $1.commands.count }
                    if output.paths.count == 1 {
                        Text("1 path · \(nodes) commands").font(.caption)
                    } else {
                        Text("\(output.paths.count) paths · \(nodes) commands").font(.caption)
                    }
                }
            }
        }
    }

    private func percent(_ label: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: label)
                Spacer()
                Text("\(Int(exactly: (value.wrappedValue * 100).rounded()) ?? 0)%").monospacedDigit()
            }
            Slider(value: value, in: 0...1, step: 0.01)
                .accessibilityLabel(Text(verbatim: label))
        }
    }

    private func areas(_ current: Int) -> [Int] {
        var options = [0] + (1...16).map { 1 << $0 }
        if !options.contains(current) { options.append(current) }
        return options.sorted()
    }
}
#endif
