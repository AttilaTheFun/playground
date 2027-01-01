import Foundation
import ShakerEditorDescription
import ShakerMedia

/// Add one ordinary Swift source to a target that already declares both
/// products. No manifest, existing file or resource is ever modified.
public struct ProjectMediaCreation: Sendable {
    public typealias Location = ProjectMediaOptions.Location
    public typealias Source = ProjectMediaOptions.Source
    public typealias Issue = ProjectMediaOptions.Issue

    public let package: SwiftPackageFolder
    public let path: String
    public let document: MediaDocument

    /// A pure inventory query. A target with a literal sources list can
    /// receive a new file only through an existing listed directory.
    public static func locations(in package: SwiftPackageFolder) -> [Location] {
        #if canImport(Darwin) || canImport(Glibc)
        guard let manifest = package.summary, let index = package.inventory, index.omission == nil,
              !package.hasDraft("Package.swift"), package.paths.count < 4096 else { return [] }
        return ProjectMediaOptions.locations(in: manifest, project: package.directory.identity,
                                             directories: index.directories, resources: index.resourcePaths)
        #else
        return []
        #endif
    }

    /// Resolve the author's editor registrations without loading a plugin.
    public static func sources(at location: Location, in package: SwiftPackageFolder) throws -> [Source] {
        guard locations(in: package).contains(location) else { throw Issue.target }
        guard !package.hasDraft("Editor.swift") else { throw Issue.editor }
        var configuration = EditorConfiguration.standard
        if package.paths.contains("Editor.swift") {
            let data = try ProjectExport.read("Editor.swift", in: package.directory, limit: 65_536)
            configuration = try EditorConfiguration(manifest: String(decoding: data, as: UTF8.self))
        }
        return ProjectMediaOptions.sources(at: location, configuration: configuration)
    }

    public static func path(named name: String, at location: Location, in package: SwiftPackageFolder) throws -> String {
        guard let summary = package.summary else { throw Issue.target }
        return try ProjectMediaOptions.path(named: name, at: location, in: summary,
                                            project: package.directory.identity,
                                            paths: package.paths + package.missingDrafts,
                                            directories: package.inventory?.directories ?? [])
    }

    /// Call off the main actor, then adopt the returned inventory into the
    /// current draft set and select the new source by its package path.
    public init(named name: String, source: Source, at location: Location, in original: SwiftPackageFolder) throws {
        try Task.checkCancellation()
        guard Self.locations(in: original).contains(location) else { throw Issue.target }
        let current = try original.refreshed()
        guard original.manifestBytes == current.manifestBytes, Self.locations(in: current).contains(location)
        else { throw Issue.stale }
        path = try Self.path(named: name, at: location, in: current)
        if case .resource(let file) = source,
           !location.resources.contains(where: { $0.utf8.elementsEqual(file.utf8) }) { throw Issue.resource }
        guard try Self.sources(at: location, in: current).contains(source) else { throw Issue.editor }
        let recipe = ProjectMediaOptions.recipe(source)
        let snapshot = recipe.resourcePaths.isEmpty ? nil : try ProjectMedia(recipe, in: current)
        let text = try recipe.swiftSource()
        let bytes = Data(text.utf8)
        let content = try ProjectContent.read(current)
        guard content.problem == nil, content.items.count < 4096,
              content.sources.values.reduce(bytes.count, { $0 + $1.utf8.count }) <= 32 * 1024 * 1024,
              try MediaDocument(swiftSource: text) == recipe else { throw Issue.stale }
        try snapshot?.check(in: current)
        guard try ProjectExport.read("Package.swift", in: current.directory, limit: 65_536) == current.manifestBytes
        else { throw Issue.stale }
        guard let leaf = try ProjectExport.components(path).last else { throw Issue.name }
        try ProjectPublication.publish(bytes, named: leaf, in: location.directory, root: current.directory, readOnly: false)
        package = try current.refreshed()
        guard package.manifestBytes == current.manifestBytes, package.paths.contains(path),
              try package.open(path).original == bytes else { throw Issue.stale }
        try snapshot?.check(in: package)
        document = snapshot?.document ?? recipe
    }
}
