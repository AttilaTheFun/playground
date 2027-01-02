import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerTools
import ShakerToolRunner
import ShakerWorkspace
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The caller chooses a file and optionally one provider when opening
/// the session. A tool call cannot name another file or grant more access.
public struct AssetTools: Sendable {
    public struct Choice: Encodable, Sendable {
        public let id: String
        public let name: String
        public let input: String
        public let output: String
        public let formats: [String]
        public let settings: [ToolSetting]?
        public let available: Bool
        public let needsApproval: Bool
    }

    public struct Product: Sendable {
        public let bytes: Data
        public let match: Double?
        public let exact: Bool?
    }

    public let file: String
    private let input: Data
    private let entries: [ToolCatalog.Entry]
    private let approved: ToolModule?
    private let runner = ToolRunner()

    private static func open(_ url: URL?) throws -> (SwiftPackageFolder?, ToolCatalog) {
        guard let url else { return (nil, ToolCatalog(configuration: .standard)) }
        guard let package = try SwiftPackageFolder(opening: url, includingResources: true) else {
            throw ToolError("Select a directory with a Package.swift file.")
        }
        return (package, try ToolCatalog(package: package))
    }

    public static func list(in package: URL? = nil) throws -> [Choice] {
        try open(package).1.entries.map { try choice($0, approved: false) }
    }

    private static func formats(_ entry: ToolCatalog.Entry) -> [String] {
        switch entry.registration {
        case .liveTrace: return ["swift", "svg", "bmp", "dxf"]
        case .reconstructSound: return ["swift", "wav"]
        default:
            guard entry.isPortable else { return [] }
            switch entry.registration.output {
            case "PCMBuffer": return ["wav"]
            case "RGBImage": return ["bmp"]
            case "String": return ["txt"]
            default: return []
            }
        }
    }

    private static func choice(_ entry: ToolCatalog.Entry, approved: Bool,
                               fields: [ToolSetting]? = nil) throws -> Choice {
        let tool = entry.registration
        let portable = entry.isPortable && ToolRunner.hasPortableRuntime && (approved || entry.artifactPath != nil)
        return try Choice(id: tool.id, name: tool.name, input: tool.input, output: tool.output,
                          formats: formats(entry),
                          settings: entry.isBuiltIn ? ToolActions.fields(for: tool) : fields,
                          available: entry.isBuiltIn || portable,
                          needsApproval: !entry.isBuiltIn && !approved)
    }

    public init(selected file: URL, package: URL? = nil, allowing id: String? = nil, module: URL? = nil) throws {
        let inputType: String
        switch file.pathExtension.lowercased() {
        case "wav", "wave": inputType = "PCMBuffer"
        case "bmp": inputType = "RGBImage"
        case "txt": inputType = "String"
        default: throw ToolError("Choose a WAV, BMP or UTF-8 text file.")
        }
        let (folder, catalog) = try Self.open(package)
        let choices = catalog.matching(input: inputType)
        var approved: ToolModule?
        if let id {
            guard let item = choices.first(where: { $0.id == id }) else {
                throw ToolError("Choose a tool registered for this kind of file.")
            }
            if item.isPortable, let folder {
                if let module { approved = try ToolModule(entry: item, selected: module) }
                else { approved = try item.load(in: folder) }
            } else if !item.isBuiltIn || module != nil {
                throw ToolModule.Failure.unsupported
            }
        } else if module != nil { throw ToolError("Select a provider before granting a module.") }
        self.file = file.lastPathComponent
        entries = choices
        self.approved = approved
        input = try Self.read(file)
    }

    public func inspect() async throws -> [Choice] {
        var result = [Choice]()
        for entry in entries {
            if let approved, approved.entry == entry {
                let fields = try await runner.inspect(module: approved, entry: entry)
                result.append(try Self.choice(entry, approved: true, fields: fields))
            } else {
                result.append(try Self.choice(entry, approved: false))
            }
        }
        return result
    }

    public func process(id: String, settings: [String: String] = [:], format: String) async throws -> Product {
        try Task.checkCancellation()
        guard let item = entries.first(where: { $0.id == id }), Self.formats(item).contains(format) else {
            throw ToolError("Choose a registered tool and one of its output formats.")
        }
        if item.isBuiltIn {
            let result = try await ToolActions.run(item.registration, input: input, settings: settings, format: format)
            return Product(bytes: result.bytes, match: result.match?.score, exact: result.match?.exact)
        }
        guard let approved, approved.entry == item else {
            throw ToolError("This provider was not approved when the asset was selected.")
        }
        let request = try ToolRequest(entry: item, input: input, settings: settings)
        let bytes = try await runner.process(module: approved, request: request)
        return Product(bytes: bytes, match: nil, exact: nil)
    }

    private static func read(_ url: URL) throws -> Data {
        guard url.isFileURL, !url.path.utf8.contains(0), ["", "localhost"].contains(url.host ?? "") else {
            throw ProjectExportError.unsafePath
        }
        #if canImport(Darwin) || canImport(Glibc)
        let fd = openat(AT_FDCWD, url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw ProjectExportError.unsafePath }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1 else { throw ProjectExportError.unsafePath }
        let count = info.st_size
        guard count >= 0, count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var data = Data()
        while data.count < count {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(1_048_576, Int(count) - data.count)), !chunk.isEmpty
            else { throw ProjectExportError.changed }
            data.append(chunk)
        }
        guard fstat(fd, &info) == 0, info.st_nlink == 1, info.st_size == count else { throw ProjectExportError.changed }
        return data
        #else
        throw ProjectExportError.unsafePath
        #endif
    }
}
