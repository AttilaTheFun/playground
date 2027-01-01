import ShakerEditorDescription

/// A host can link tools from Swift packages and offer them by their manifest
/// declarations. Registries are local values and never load code from disk.
public struct ToolRegistry: Sendable {
    public enum Failure: Error, Equatable {
        case signature, duplicate, missing
    }

    public private(set) var registrations: [ToolRegistration] = []
    private var tools: [String: any Tool & Sendable] = [:]

    public init() {}

    /// Check advertised types at registration, and concrete types again when
    /// invoked. Package product and module names can legitimately differ.
    public mutating func register<T: Tool & Sendable>(_ registration: ToolRegistration, tool: T) throws {
        func matches<Value>(_ name: String, _ type: Value.Type) -> Bool {
            name == String(describing: type) || name == String(reflecting: type)
        }
        guard matches(registration.type, T.self), matches(registration.input, T.Input.self),
              matches(registration.output, T.Output.self) else { throw Failure.signature }
        guard tools[registration.id] == nil else { throw Failure.duplicate }
        tools[registration.id] = tool
        registrations.append(registration)
    }

    public func tool<T: Tool>(id: String, as type: T.Type) -> T? {
        tools[id] as? T
    }

    public func process<Input: Sendable, Output: Sendable>(
        id: String, input: Input, as output: Output.Type = Output.self
    ) async throws -> Output {
        guard let tool = tools[id] else { throw Failure.missing }
        guard let selected = tool as? any Tool<Input, Output> else { throw Failure.signature }
        try Task.checkCancellation()
        let result = try await selected.process(input: input)
        try Task.checkCancellation()
        return result
    }
}
