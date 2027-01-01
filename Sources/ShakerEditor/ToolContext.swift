/// Values provided to a tool's view tree. An empty context outside a panel
/// is harmless. A child can only ask for the exact tool that owns the panel.
public struct ToolContext: Sendable {
    @MainActor private final class Contents {
        let tool: ObjectIdentifier
        let binding: Any
        let input: Any
        let output: Any?
        let run: @MainActor () -> Void
        let cancel: @MainActor () -> Void
        let apply: @MainActor () -> Void

        init<T: Tool>(_ binding: EditorBinding<T>, input: T.Input, output: T.Output?,
                      onRun: @escaping @MainActor () -> Void,
                      onCancel: @escaping @MainActor () -> Void,
                      onApply: @escaping @MainActor () -> Void) {
            tool = ObjectIdentifier(T.self)
            self.binding = binding
            self.input = input
            self.output = output
            run = onRun
            cancel = onCancel
            apply = onApply
        }
    }

    private let contents: Contents?
    public let isRunning: Bool
    public let progress: Double?
    public let errorMessage: String?

    public init() {
        contents = nil
        isRunning = false
        progress = nil
        errorMessage = nil
    }

    /// For hosts with their own renderer, a worker process, or shared
    /// playback. ToolPanel sets this up automatically for local Swift tools.
    @MainActor public init<T: Tool>(
        tool: EditorBinding<T>, input: T.Input, output: T.Output?,
        isRunning: Bool = false, progress: Double? = nil, errorMessage: String? = nil,
        onRun: @escaping @MainActor () -> Void,
        onCancel: @escaping @MainActor () -> Void,
        onApply: @escaping @MainActor () -> Void
    ) {
        contents = Contents(tool, input: input, output: output,
                            onRun: onRun, onCancel: onCancel, onApply: onApply)
        self.isRunning = isRunning
        self.progress = progress.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.errorMessage = errorMessage
    }

    @MainActor public func input<T: Tool>(for type: T.Type) -> T.Input? {
        guard let contents, contents.tool == ObjectIdentifier(type) else { return nil }
        return contents.input as? T.Input
    }

    @MainActor public func output<T: Tool>(for type: T.Type) -> T.Output? {
        guard let contents, contents.tool == ObjectIdentifier(type) else { return nil }
        return contents.output as? T.Output
    }

    @MainActor public func configuration<T: Tool>(for type: T.Type) -> EditorBinding<T>? {
        guard let contents, contents.tool == ObjectIdentifier(type) else { return nil }
        return contents.binding as? EditorBinding<T>
    }

    @MainActor public func run() { contents?.run() }
    @MainActor public func cancel() { contents?.cancel() }
    @MainActor public func apply() {
        guard !isRunning, errorMessage == nil, contents?.output != nil else { return }
        contents?.apply()
    }
}

#if canImport(SwiftUI)
import SwiftUI

private struct ToolContextKey: EnvironmentKey {
    static let defaultValue = ToolContext()
}

public extension EnvironmentValues {
    var toolContext: ToolContext {
        get { self[ToolContextKey.self] }
        set { self[ToolContextKey.self] = newValue }
    }
}
#endif
