import Foundation
import ShakerEditorDescription
import ShakerMedia

/// One explicit grant of a typed value and settings. Canonicalizing the
/// source strips container metadata before passing bytes to an extension.
public struct ToolRequest: Sendable {
    public let entry: ToolCatalog.Entry
    public let input: Data
    public let settings: [String: String]

    public init(entry: ToolCatalog.Entry, input: Data, settings: [String: String] = [:]) throws {
        guard entry.isPortable else { throw ToolModule.Failure.unsupported }
        guard settings.count <= 32, settings.allSatisfy({
            (1...128).contains($0.key.utf8.count) && $0.value.utf8.count <= 4_096
        }) else { throw ToolSetting.Failure.oversized }
        self.entry = entry
        self.settings = settings
        self.input = try Self.canonical(input, type: entry.registration.input)
    }

    /// Require the declared output type and strip metadata on return.
    public func validated(_ output: Data) throws -> Data {
        try Self.canonical(output, type: entry.registration.output)
    }

    private static func canonical(_ bytes: Data, type: String) throws -> Data {
        guard bytes.count <= ToolMessage.valueLimit else { throw ToolMessage.Failure.tooLarge }
        switch type {
        case "RGBImage": return try RGBImage(bmp: bytes).bmp()
        case "PCMBuffer": return try PCMBuffer(wav: bytes).wav()
        case "String":
            guard String(data: bytes, encoding: .utf8) != nil else { throw ToolModule.Failure.refused }
            return bytes
        default: throw ToolModule.Failure.unsupported
        }
    }
}
