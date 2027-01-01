import Foundation
import ShakerEditorDescription
import ShakerMedia

/// A receipt from this editing session. Never infer ownership from a
/// filename, an existing recipe or the contents of an opened package.
public struct ProjectMediaImport: Equatable, Sendable {
    public let sourcePath: String
    public let path: String
    public let name: String
    let bytes: Data
    public var byteCount: Int { bytes.count }
    public var recoveryName: String { ".shaker-recovery-" + name }

    init?(_ publication: MediaPublication, action: MediaAssetAction, sourcePath: String) {
        guard case .importSource(let data) = action, publication.files.count == 1,
              let file = publication.files.first, data == file.bytes,
              publication.document.resourcePaths == [file.path],
              let name = try? ProjectExport.components(file.path).last,
              name.hasPrefix("Import-"), name.hasSuffix(".wav") || name.hasSuffix(".bmp")
        else { return nil }
        self.sourcePath = sourcePath
        self.path = file.path
        self.name = name
        bytes = data
    }

    /// This only controls visibility. The complete saved inventory and all
    /// source files are checked again before excluding a single byte.
    public func unused(by document: MediaDocument, at source: String) -> Bool {
        guard source.utf8.elementsEqual(sourcePath.utf8),
              !document.resourcePaths.contains(where: { $0.lowercased() == path.lowercased() }) else { return false }
        switch document {
        case .image: return name.hasSuffix(".bmp")
        case .audio: return name.hasSuffix(".wav")
        default: return false
        }
    }

    public enum Issue: LocalizedError, Equatable {
        case changed, inUse, unknown(String), emptyFolder
        public var errorDescription: String? {
            switch self {
            case .changed: "The project or import changed. Keep the original and reopen the saved project."
            case .inUse: "Another source still uses this import. Keep the original or update that source first."
            case .unknown(let path): "Shaker can’t verify the media references in \(path). The original stays in the project."
            case .emptyFolder: "Keep a resource in this folder so SwiftPM can include it in the package."
            }
        }
    }

    static let sourceLimit = 128
    static let byteLimit = 16 * 1024 * 1024

    /// The native move and the browser's optional ZIP omission share the
    /// same conservative rule. No source, manifest or plug-in is executed.
    func check(sources: [String: Data], resources: Set<String>, owner: String, saved: Data) throws {
        guard sources.count <= Self.sourceLimit, sources.values.reduce(0, { $0 + $1.count }) <= Self.byteLimit,
              let index = resources.firstIndex(of: path), resources[index].utf8.elementsEqual(path.utf8),
              saved == bytes, sources[sourcePath]?.elementsEqual(owner.utf8) == true else { throw Issue.changed }
        guard let manifest = sources["Package.swift"], let package = PackageSummary(source: manifest),
              let module = package.sourceTarget(containing: sourcePath), let target = package.targets[module],
              target.resources.contains(where: { path.hasPrefix((target.path == "." ? "" : target.path + "/") + $0 + "/") })
        else { throw Issue.unknown("Package.swift") }

        let parent = String(path.dropLast(name.count))
        guard resources.contains(where: { $0 != path && $0.hasPrefix(parent) }) else { throw Issue.emptyFolder }
        let supported = [".bmp", ".wav", ".png", ".jpg", ".jpeg"]
        for resource in resources {
            let folded = resource.lowercased()
            guard supported.contains(where: { folded.hasSuffix($0) }) else {
                throw Issue.unknown(resource)
            }
        }
        for (file, data) in sources {
            try Task.checkCancellation()
            guard let text = String(data: data, encoding: .utf8) else { throw Issue.unknown(file) }
            guard !text.lowercased().contains(name.lowercased()) else { throw Issue.inUse }
            if file == "Package.swift" { continue }
            if file == "Editor.swift" {
                guard (try? EditorConfiguration(manifest: text)) != nil else { throw Issue.unknown(file) }
                continue
            }
            if file != sourcePath, CreativeTemplate.support[file] == data { continue }
            guard let media = try? MediaDocument(swiftSource: text) else { throw Issue.unknown(file) }
            guard !media.resourcePaths.contains(where: { $0.lowercased() == path.lowercased() }) else { throw Issue.inUse }
            guard resources.isSuperset(of: media.resourcePaths) else { throw Issue.unknown(file) }
            guard file != sourcePath || unused(by: media, at: file) else { throw Issue.changed }
        }
    }
}
