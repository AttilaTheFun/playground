import Foundation
import ShakerMedia

/// Capture every external input and frozen render as one editor snapshot.
/// Subsequent edits must still refer to the same bytes in the granted project.
public struct ProjectMedia: Sendable {
    public let path: String
    public let paths: [String]
    public let document: MediaDocument
    private let originals: [String: Data]
    private let directory: PackageDirectory

    public init(_ recipe: MediaDocument, in package: SwiftPackageFolder) throws {
        let paths = recipe.resourcePaths
        guard let path = paths.first, let inventory = package.inventory,
              inventory.omission == nil, paths.allSatisfy({ name in
                  guard let index = inventory.resourcePaths.firstIndex(of: name) else { return false }
                  return inventory.resourcePaths[index].utf8.elementsEqual(name.utf8)
              }) else { throw MediaFailure.invalidResource }
        var snapshots = [String: Data]()
        document = try recipe.resolving { name in
            guard paths.contains(name), snapshots[name] == nil else { throw MediaFailure.invalidResource }
            let data = try ProjectExport.read(name, in: package.directory, limit: MediaDocument.resourceByteLimit)
            snapshots[name] = data
            return data
        }
        guard snapshots.count == paths.count else { throw MediaFailure.invalidResource }
        self.path = path
        self.paths = paths
        directory = package.directory
        originals = snapshots
    }

    public func check(in package: SwiftPackageFolder) throws {
        guard package.directory.identity == directory.identity,
              let inventory = package.inventory, inventory.omission == nil else { throw ProjectExportError.changed }
        for path in paths {
            guard inventory.resourcePaths.contains(path),
                  try ProjectExport.read(path, in: directory, limit: MediaDocument.resourceByteLimit) == originals[path]
            else { throw ProjectExportError.changed }
        }
    }
}
