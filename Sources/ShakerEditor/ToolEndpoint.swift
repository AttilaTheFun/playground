import Foundation
import ShakerEditorDescription

/// The portable profile performs a bounded value transformation between
/// invocations of the host. A synchronous Swift witness also satisfies
/// Tool.process(input:) async throws. The host supplies cancellation and
/// resource limits by running the call in an isolated interpreter.
public protocol PortableTool: Tool, EditableModel where Input == Output {
    nonisolated func process(input: Input) throws -> Output
}

/// The provider's side of the bridge. The host decides which bytes to
/// grant and validates every output independently.
public struct ToolEndpoint<T: PortableTool> {
    private let id: String
    private let initial: T

    public init(id: String, initial: T) {
        self.id = id
        self.initial = initial
    }

    public func respond(to data: Data, decode: (Data) throws -> T.Input,
                        encode: (T.Output) throws -> Data) throws -> Data {
        let request = try ToolMessage(data: data)
        guard request.id == id, request.type == String(describing: T.Input.self) else {
            throw ToolMessage.Failure.wrongTool
        }
        switch request.action {
        case .inspect:
            return try request.reply(fields: T.toolSettings()).encoded()
        case .process:
            let tool = try initial.configured(with: request.values)
            let output = try tool.process(input: decode(request.payload))
            return try request.reply(payload: encode(output)).encoded()
        case .result, .settings:
            throw ToolMessage.Failure.malformed
        }
    }
}
