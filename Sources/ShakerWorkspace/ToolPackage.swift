import Foundation
import ShakerEditorDescription

extension ToolCatalog {
    public init(package: SwiftPackageFolder) throws {
        let configuration: EditorConfiguration
        if package.paths.contains("Editor.swift") {
            let data = try ProjectExport.read("Editor.swift", in: package.directory, limit: 65_536)
            guard let text = String(data: data, encoding: .utf8) else { throw ProjectError.invalidText }
            configuration = try EditorConfiguration(manifest: text)
        } else {
            configuration = .standard
        }
        let inventory = package.inventory
        let paths = inventory?.omission == nil ? inventory?.resourcePaths ?? [] : []
        self.init(configuration: configuration, resourcePaths: Set(paths))
    }
}

extension ToolCatalog.Entry {
    /// Only an exact resource in the opened package can be loaded this way.
    public func load(in package: SwiftPackageFolder) throws -> ToolModule {
        guard isPortable else { throw ToolModule.Failure.unsupported }
        guard let artifactPath, let inventory = package.inventory, inventory.omission == nil,
              inventory.resourcePaths.contains(artifactPath) else { throw ToolModule.Failure.missing }
        guard try ToolCatalog(package: package).entries.contains(self) else { throw ToolModule.Failure.changed }
        let data = try ProjectExport.read(artifactPath, in: package.directory, limit: ToolModule.limit)
        return try ToolModule(entry: self, data: data)
    }
}

extension ToolModule {
    /// The caller grants access to this specific file while it is read.
    public init(entry: ToolCatalog.Entry, selected url: URL) throws {
        let module = try GuestEditorArtifact(selected: url)
        try self.init(entry: entry, name: module.name, data: module.data)
    }
}
