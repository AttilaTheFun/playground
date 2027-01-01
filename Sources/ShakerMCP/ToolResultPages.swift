import Foundation

/// Keep large WAV files and generated Swift below the transport limit.
/// A successful new result retires the previous result's cursors.
struct ToolResultPages: Sendable {
    private let token = UUID().uuidString + "-"
    private let chunk = 192 * 1024
    let format: String
    let product: AssetTools.Product

    func page(_ cursor: String?) throws -> [String: Any] {
        let bytes = product.bytes
        let offset: Int
        if let cursor {
            guard cursor.hasPrefix(token), let start = Int(cursor.dropFirst(token.count)),
                  start > 0, start < bytes.count, start.isMultiple(of: chunk),
                  cursor == token + String(start) else { throw ToolError("Unknown result cursor.") }
            offset = start
        } else {
            offset = 0
        }
        let end = min(bytes.count, offset + chunk)
        var result: [String: Any] = [
            "format": format, "bytes": bytes.count, "offset": offset,
            "base64": bytes.subdata(in: offset..<end).base64EncodedString(),
        ]
        if end < bytes.count { result["nextCursor"] = token + String(end) }
        if let match = product.match { result["matchPercent"] = match * 100 }
        if let exact = product.exact { result["exact"] = exact }
        return result
    }
}
