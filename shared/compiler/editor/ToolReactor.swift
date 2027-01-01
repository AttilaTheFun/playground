import Foundation
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia

// The linked SwiftUI SDK expects a Swift executable entry point.
// This reactor only runs through the two explicit value exports.
@main private enum ToolReactor {
    static func main() {}
}

/// Each isolated interpreter handles one message and then releases its
/// entire linear memory. The response replaces the copied input in place.
@_cdecl("shaker_tool_alloc")
public func allocateToolBuffer(_ capacity: Int32) -> UnsafeMutablePointer<UInt8>? {
    guard capacity == ToolMessage.limit else { return nil }
    return .allocate(capacity: Int(capacity))
}

@_cdecl("shaker_tool_call")
public func callTool(_ bytes: UnsafeMutablePointer<UInt8>, _ length: Int32, _ capacity: Int32) -> Int32 {
    guard capacity == ToolMessage.limit, length > 0, length <= capacity else { return 0 }
    let request = Data(bytes: bytes, count: Int(length))
    guard let result = MainActor.assumeIsolated({
        try? respond(tool: GuestTool(), request: request)
    }), result.count <= capacity else { return 0 }
    result.copyBytes(to: bytes, count: result.count)
    return Int32(result.count)
}

private func respond<T: PortableTool>(tool: T, request: Data) throws -> Data {
    let endpoint = ToolEndpoint(id: guestToolID, initial: tool)
    return try endpoint.respond(to: request, decode: { bytes in
        let value: Any
        if T.Input.self == RGBImage.self {
            value = try RGBImage(bmp: bytes)
        } else if T.Input.self == PCMBuffer.self {
            value = try PCMBuffer(wav: bytes)
        } else if T.Input.self == String.self, let text = String(data: bytes, encoding: .utf8) {
            value = text
        } else {
            throw ToolMessage.Failure.wrongTool
        }
        guard let input = value as? T.Input else { throw ToolMessage.Failure.wrongTool }
        return input
    }, encode: { value in
        if let image = value as? RGBImage { return image.bmp() }
        if let audio = value as? PCMBuffer { return audio.wav() }
        if let text = value as? String { return Data(text.utf8) }
        throw ToolMessage.Failure.wrongTool
    })
}
