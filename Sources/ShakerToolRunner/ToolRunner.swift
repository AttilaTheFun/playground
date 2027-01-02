import Foundation
import ShakerEditorDescription
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// The provider receives the selected input only after the settings have
/// passed review. A new isolated invocation processes every request. A
/// cached schema is bound to the exact registration and reviewed bytes.
public actor ToolRunner {
    /// A package can register a provider even on hosts built without a Wasm runtime.
    public static var hasPortableRuntime: Bool {
        #if os(WASI) || canImport(WasmKit)
        true
        #else
        false
        #endif
    }

    private var schema: (module: ToolModule, fields: [ToolSetting])?

    public init() {}

    public func inspect(module: ToolModule, entry: ToolCatalog.Entry) async throws -> [ToolSetting] {
        try Task.checkCancellation()
        guard module.entry == entry else { throw ToolModule.Failure.changed }
        if let schema, schema.module.entry == entry, schema.module.data == module.data {
            return schema.fields
        }
        let message = try ToolMessage(action: .inspect, id: entry.id, type: entry.registration.input)
        let result = try await invoke(module, message)
        schema = (module, result.fields)
        return result.fields
    }

    public func process(module: ToolModule, request: ToolRequest) async throws -> Data {
        let entry = request.entry
        let fields = try await inspect(module: module, entry: entry)
        try Task.checkCancellation()
        try ToolSetting.check(fields, values: request.settings)
        let message = try ToolMessage(action: .process, id: entry.id, type: entry.registration.input,
                                      values: request.settings, payload: request.input)
        let result = try await invoke(module, message)
        let output = try request.validated(result.payload)
        try Task.checkCancellation()
        return output
    }

    private func invoke(_ module: ToolModule, _ message: ToolMessage) async throws -> ToolMessage {
        try Task.checkCancellation()
        do {
            let data = try await Self.call(module: module.data, input: message.encoded(), inspecting: message.action == .inspect)
            try Task.checkCancellation()
            return try message.response(data)
        } catch {
            try Task.checkCancellation()
            throw error as? ToolModule.Failure ?? .refused
        }
    }

    private static func call(module: Data, input: Data, inspecting: Bool) async throws -> Data {
        #if os(WASI)
        return try await BrowserToolRuntime.invoke(module: module, input: input)
        #elseif canImport(WasmKit)
        return try await ToolInterpreter.invoke(module: module, input: input, inspecting: inspecting)
        #else
        throw ToolModule.Failure.unavailable
        #endif
    }
}
