#if canImport(SwiftUI)
import SwiftUI

/// An interactive transformation with a provisional configuration. Pass a
/// binding to the draft. Commit source changes only in onApply. Increment
/// revision when supplying a new input or replacing the draft externally.
public struct ToolPanel<T: Tool & Sendable>: View where T.Input: Sendable, T.Output: Sendable {
    private let revision: Int
    fileprivate let tool: Binding<T>
    fileprivate let input: T.Input
    fileprivate let process: ToolPreview<T>.Processor
    fileprivate let apply: (T.Output) -> Void
    fileprivate var preview: ((T.Input, T.Output?) -> AnyView)?

    public init(
        tool: Binding<T>, input: T.Input, revision: Int = 0,
        process: @escaping ToolPreview<T>.Processor = { try await $0.preview(input: $1, progress: $2) },
        onApply: @escaping (T.Output) -> Void
    ) {
        self.tool = tool
        self.input = input
        self.revision = revision
        self.process = process
        apply = onApply
    }

    public init<Before: View, After: View>(
        tool: Binding<T>, input: T.Input, revision: Int = 0,
        process: @escaping ToolPreview<T>.Processor = { try await $0.preview(input: $1, progress: $2) },
        @ViewBuilder inputPreview: @escaping (T.Input) -> Before,
        @ViewBuilder outputPreview: @escaping (T.Output) -> After,
        onApply: @escaping (T.Output) -> Void
    ) {
        self.init(tool: tool, input: input, revision: revision, process: process, preview: { input, output in
            HStack {
                inputPreview(input)
                if let output { outputPreview(output) }
            }
        }, onApply: onApply)
    }

    /// Compose both previews in one adaptive layout. The output is absent
    /// until the current input and settings have finished processing.
    public init<Preview: View>(
        tool: Binding<T>, input: T.Input, revision: Int = 0,
        process: @escaping ToolPreview<T>.Processor = { try await $0.preview(input: $1, progress: $2) },
        @ViewBuilder preview: @escaping (T.Input, T.Output?) -> Preview,
        onApply: @escaping (T.Output) -> Void
    ) {
        self.init(tool: tool, input: input, revision: revision, process: process, onApply: onApply)
        self.preview = { AnyView(preview($0, $1)) }
    }

    public var body: some View {
        ToolPanelContent(panel: self).id(revision)
    }
}

private struct ToolPanelContent<T: Tool & Sendable>: View where T.Input: Sendable, T.Output: Sendable {
    let panel: ToolPanel<T>
    @State private var runner = ToolPreview<T>()
    @State private var phase = ToolPreview<T>.Phase.idle

    private var output: T.Output? { if case .ready(let value) = phase { value } else { nil } }
    private var running: Bool { if case .running = phase { true } else { false } }
    private var progress: Double? { if case .running(let value) = phase { value } else { nil } }
    private var error: String? { if case .failed(let message) = phase { message } else { nil } }

    var body: some View {
        VStack(spacing: 12) {
            if let preview = panel.preview { preview(panel.input, output) }
            panel.tool.wrappedValue
            if let error { Text(verbatim: error).font(.caption).foregroundColor(.red) }
            HStack {
                if running {
                    ProgressView(value: progress)
                    Button("Stop") { stop() }
                } else {
                    Button("Preview") { run() }
                }
                Spacer()
                Button("Apply") { commit() }.disabled(output == nil)
            }
        }
        .environment(\.toolContext, context)
        .onAppear { run() }
        .onDisappear { stop() }
    }

    private var context: ToolContext {
        let binding = Binding(get: { panel.tool.wrappedValue }, set: { value in
            panel.tool.wrappedValue = value
            run(debounce: .milliseconds(150))
        })
        let generation = runner.generation
        return ToolContext(tool: binding, input: panel.input, output: output, isRunning: running,
                           progress: progress, errorMessage: error,
                           onRun: { run() }, onCancel: { stop() }, onApply: {
            guard runner.generation == generation else { return }
            commit()
        })
    }

    private func run(debounce: Duration = .zero) {
        runner.run(panel.tool.wrappedValue, input: panel.input, debounce: debounce,
                   process: panel.process) { phase = $0 }
    }

    private func stop() {
        runner.cancel()
        phase = .idle
    }

    private func commit() {
        guard let output else { return }
        stop()
        panel.apply(output)
    }
}
#endif
