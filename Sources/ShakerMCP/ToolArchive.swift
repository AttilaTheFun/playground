import Foundation
import ShakerEditorDescription
import ShakerToolRunner
import ShakerWorkspace

/// The explicit CLI export grants one package and one portable provider.
/// It is intentionally separate from ordinary source exports and MCP calls.
public enum ToolArchive {
    public enum Failure: LocalizedError, Equatable {
        case client, registration, conflictingModule, size

        public var errorDescription: String? {
            switch self {
            case .client: "Choose a package with a readable Package.swift, a Swift target and an Editor.swift."
            case .registration: "Select an image or audio tool registered for an enabled editor in this package."
            case .conflictingModule: "This project contains a different module at the registered tool path."
            case .size: "The browser accepts up to 2,048 files and 16 MiB of combined contents, including the tool."
            }
        }
    }

    public static func pack(id: String, package root: URL, module selected: URL) async throws -> Data {
        guard let package = try SwiftPackageFolder(opening: root, includingResources: true) else { throw Failure.client }
        // Begin with the normal export's approved files, privacy checks and
        // exclusions. A target or registration never grants extra paths.
        let archive = try ProjectExport.sourceZIP(package)
        guard archive.count <= 26 * 1024 * 1024 else { throw Failure.size }
        var files = try ProjectArchive.files(in: archive)
        guard let manifest = files["Package.swift"], let summary = PackageSummary(source: manifest),
              files.keys.contains(where: { summary.sourceTarget(containing: $0) != nil }),
              let source = files["Editor.swift"], source.count <= 65_536,
              let text = String(data: source, encoding: .utf8) else { throw Failure.client }
        let configuration = try EditorConfiguration(manifest: text)
        let catalog = ToolCatalog(configuration: configuration, resourcePaths: package.inventory?.resourcePaths ?? [])
        guard let entry = catalog.entries.first(where: { $0.id == id }), entry.isPortable,
              (entry.registration.input == "RGBImage" && configuration.editors.contains(.image)) ||
                (entry.registration.input == "PCMBuffer" && configuration.editors.contains(.audio))
        else { throw Failure.registration }
        let module = try ToolModule(entry: entry, selected: selected)
        let path = "Resources/\(entry.registration.product)/\(entry.registration.type).wasm"
        guard files.count < 2_048, files.values.reduce(module.data.count, { $0 + $1.count }) <= 16 * 1024 * 1024
        else { throw Failure.size }
        files[path] = module.data
        // Validate the additional bytes too, before any code is invoked.
        let output = try ProjectExport.zip(files)
        try check(module, in: package, at: path)
        // This runs only the isolated inspector, with no file or input grant.
        _ = try await ToolRunner().inspect(module: module, entry: entry)
        try Task.checkCancellation()
        let current = try package.refreshed()
        guard try ProjectExport.sourceZIP(current) == archive,
              try ToolModule(entry: entry, selected: selected).data == module.data else {
            throw ProjectExportError.changed
        }
        try check(module, in: current, at: path)
        return output
    }

    private static func check(_ module: ToolModule, in package: SwiftPackageFolder, at path: String) throws {
        guard let inventory = package.inventory, inventory.omission == nil,
              try ToolCatalog(package: package).entries.contains(module.entry) else { throw ProjectExportError.changed }
        let aliases = inventory.resourcePaths.filter { $0.lowercased() == path.lowercased() }
        if !aliases.isEmpty {
            guard aliases == [path], try module.entry.load(in: package).data == module.data else {
                throw Failure.conflictingModule
            }
        }
    }
}
