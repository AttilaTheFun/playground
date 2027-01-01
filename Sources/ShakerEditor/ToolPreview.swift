import Foundation

/// One independent preview per panel. The callback only sees the latest
/// generation, including when a cancelled processor returns much later.
@MainActor public final class ToolPreview<T: Tool & Sendable> where T.Input: Sendable, T.Output: Sendable {
    public enum Phase: Sendable {
        case idle, running(Double?), ready(T.Output), failed(String)
    }
    public typealias Processor =
        @Sendable (T, T.Input, @escaping @Sendable (Double) -> Void) async throws -> T.Output
    private var active: Task<Void, Never>?
    public private(set) var generation: UInt64 = 0

    public init() {}

    public func cancel() {
        generation &+= 1
        active?.cancel()
        active = nil
    }

    @discardableResult public func run(
        _ tool: T, input: T.Input, debounce: Duration = .zero,
        process: @escaping Processor = { try await $0.preview(input: $1, progress: $2) },
        receive: @escaping @MainActor @Sendable (Phase) -> Void
    ) -> Task<Void, Never> {
        cancel()
        let request = generation
        let work = Task { [weak self] in
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
                try Task.checkCancellation()
                let output = try await process(tool, input) { [weak self] progress in
                    guard progress.isFinite else { return }
                    Task { @MainActor in
                        guard let self, self.generation == request, self.active != nil else { return }
                        receive(.running(min(1, max(0, progress))))
                    }
                }
                try Task.checkCancellation()
                guard let self, self.generation == request else { return }
                self.active = nil
                receive(.ready(output))
            } catch {
                guard let self, self.generation == request else { return }
                self.active = nil
                receive(error is CancellationError ? .idle : .failed(error.localizedDescription))
            }
        }
        active = work
        receive(.running(nil))
        return work
    }

    deinit { active?.cancel() }
}
