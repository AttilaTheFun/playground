/// A typed transformation with a SwiftUI interface. Calling process(input:)
/// never needs a window, an editor, a binding or a host. The SwiftUI body can
/// read the values being previewed through EnvironmentValues.toolContext.
///
/// Keep parameters in the value, so every call uses one snapshot. Long-running
/// implementations should check for task cancellation and report progress.
public protocol Tool<Input, Output>: EditorView {
    associatedtype Input
    associatedtype Output

    nonisolated func process(input: Input) async throws -> Output
}

/// Reports belong to one call and its child tasks. Processing a value outside
/// a host works identically and does not retain a callback or create UI.
public enum ToolProgress {
    // The portable SDK is compiled with only the project macro plug-in.
    private static let reporter = TaskLocal<(@Sendable (Double) -> Void)?>(wrappedValue: nil)

    public static func report(_ fraction: Double) {
        guard fraction.isFinite, !Task.isCancelled else { return }
        reporter.get()?(min(1, max(0, fraction)))
    }

    public static func reporting<Result>(_ receive: @escaping @Sendable (Double) -> Void,
                                         operation: () async throws -> Result) async rethrows -> Result {
        try await reporter.withValue(receive) { try await operation() }
    }
}

public extension Tool where Self: Sendable, Input: Sendable, Output: Sendable {
    /// Run a snapshot away from the UI executor. Cancellation propagates both
    /// before launch and while executing. Throw away a late result even if the
    /// implementation itself neglected to check cancellation.
    nonisolated func preview(input: Input,
                             progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Output {
        try Task.checkCancellation()
        let task = Task.detached(priority: Task.currentPriority) {
            try Task.checkCancellation()
            return try await ToolProgress.reporting(progress) {
                try await process(input: input)
            }
        }
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            task.cancel()
        }
    }
}
