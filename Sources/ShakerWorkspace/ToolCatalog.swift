import Foundation
import ShakerEditorDescription

/// Discovery uses only the literal Editor.swift and the host's inventory.
/// Selecting a catalog entry never invokes the provider or a package manifest.
public struct ToolCatalog: Equatable, Sendable {
    public struct Entry: Hashable, Identifiable, Sendable {
        public let registration: ToolRegistration
        public let artifactPath: String?
        public var id: String { registration.id }
        public var isBuiltIn: Bool { registration == .liveTrace || registration == .reconstructSound }
        public var isPortable: Bool {
            !isBuiltIn && registration.input == registration.output &&
                ["RGBImage", "PCMBuffer", "String"].contains(registration.input)
        }
    }

    public let entries: [Entry]

    public init(configuration: EditorConfiguration, resourcePaths: Set<String> = []) {
        var seen = Set<String>()
        entries = configuration.tools.prefix(64).compactMap { item in
            guard Self.identifier(item.product), Self.identifier(item.type, qualified: true),
                  Self.identifier(item.input, qualified: true), Self.identifier(item.output, qualified: true),
                  item.product != "Shaker" || item == .liveTrace || item == .reconstructSound,
                  seen.insert(item.id).inserted else { return nil }
            let path = "Resources/\(item.product)/\(item.type).wasm"
            let available = item.product != "Shaker" && resourcePaths.contains(path)
            return Entry(registration: item, artifactPath: available ? path : nil)
        }
    }

    public func matching(input: String) -> [Entry] {
        entries.filter { $0.registration.input == input }
    }

    private static func identifier(_ value: String, qualified: Bool = false) -> Bool {
        guard (1...180).contains(value.utf8.count) else { return false }
        let names = value.split(separator: ".", omittingEmptySubsequences: false)
        return (qualified || names.count == 1) && names.allSatisfy { part in
            guard part != "_", let first = part.first, first == "_" || first.isLetter else { return false }
            return part.allSatisfy { $0.isASCII && ($0 == "_" || $0.isNumber || $0.isLetter) }
        }
    }
}

/// A snapshot of the exact bytes selected for review. Running a tool never
/// opens a file, including when the selected path has changed on disk.
public struct ToolModule: Sendable {
    public enum Failure: LocalizedError, Equatable, Sendable {
        case missing, invalid, unsupported, changed, unavailable, refused, timedOut
        public var errorDescription: String? {
            switch self {
            case .missing: "Choose a local tool file or include its Wasm module in the project."
            case .invalid: "Choose a WebAssembly 1 module up to 32 MiB."
            case .unsupported: "Portable tools accept and return the same type of RGB image, PCM audio or text."
            case .changed: "This registration changed. Review the new tool before running it."
            case .unavailable: "This build does not include the portable tool runtime."
            case .refused: "The tool could not process this input. Check its type, limits and settings."
            case .timedOut: "The tool exceeded its time limit."
            }
        }
    }

    public static let limit = 32 * 1024 * 1024
    public let entry: ToolCatalog.Entry
    public let name: String
    public let data: Data

    public init(entry: ToolCatalog.Entry, data: Data) throws {
        try self.init(entry: entry, name: entry.artifactPath ?? entry.registration.type + ".wasm", data: data)
    }

    init(entry: ToolCatalog.Entry, name: String, data: Data) throws {
        guard entry.isPortable else { throw Failure.unsupported }
        guard data.count <= Self.limit, data.starts(with: [0, 97, 115, 109, 1, 0, 0, 0]) else {
            throw Failure.invalid
        }
        self.entry = entry
        self.name = name
        self.data = data
    }
}
