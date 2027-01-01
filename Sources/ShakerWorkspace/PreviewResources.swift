import Foundation

/// Resolve only explicitly declared files in the editor's inventory. Like
/// SwiftPM, .copy preserves a directory and .process flattens ordinary data.
struct PreviewResource: Equatable, Sendable {
    let path: String
    let destination: String

    static func resolve(_ target: PackageSummary.Target, in folder: SwiftPackageFolder,
                        remaining: inout Int, seen: inout Set<String>) throws -> [Self] {
        guard !target.resources.isEmpty else { return [] }
        guard let inventory = folder.inventory, inventory.omission == nil else { throw ProjectProgram.Issue.resources }
        let candidates = inventory.resourcePaths.sorted()
        var destinations = Set<String>()
        var result = [Self]()
        for entry in target.resources {
            let path = target.path == "." ? entry : target.path + "/" + entry
            let before = result.count
            let copy = target.copiedResources.contains(entry)
            let leaf = (entry as NSString).lastPathComponent
            func matches(_ item: String) -> Bool { item == path || item.hasPrefix(path + "/") }
            guard !folder.paths.contains(where: matches) else { throw ProjectProgram.Issue.resources }
            for file in candidates where matches(file) {
                guard remaining > 0 else { throw ProjectProgram.Issue.tooLarge }
                let parts = try ProjectExport.components(file)
                guard file.utf8.starts(with: path.utf8), seen.insert(file).inserted, let last = parts.last,
                      copy || !parts.contains(where: { $0.hasSuffix(".xcassets") || $0.hasSuffix(".lproj")
                          || $0.hasSuffix(".storyboard") || $0.hasSuffix(".xib") })
                else { throw ProjectProgram.Issue.resources }
                let destination = copy ? leaf + file.dropFirst(path.count) : last
                let key = destination.lowercased()
                guard !destinations.contains(where: { key.hasPrefix($0 + "/") || $0.hasPrefix(key + "/") }),
                      destinations.insert(key).inserted else { throw ProjectProgram.Issue.resources }
                remaining -= 1
                result.append(Self(path: file, destination: destination))
            }
            guard result.count > before else { throw ProjectProgram.Issue.resources }
        }
        return result
    }
}

/// A guest receives data in the compiled module. Its private WASI /tmp
/// disappears on Stop. No host path, external bundle or checkout is mounted.
struct PreviewBundle: Equatable, Sendable {
    let module: String
    let files: [String: Data]

    static func read(_ modules: [ProjectProgram.Module], from directory: PackageDirectory) throws -> [Self] {
        var remaining = 2 * 1_024 * 1_024
        var bundles = [Self]()
        for module in modules where !module.resources.isEmpty {
            var files = [String: Data]()
            for resource in module.resources {
                try Task.checkCancellation()
                let data: Data
                do { data = try ProjectExport.read(resource.path, in: directory, limit: remaining) }
                catch ProjectExportError.tooLarge { throw ProjectProgram.Issue.tooLarge }
                files[resource.destination] = data
                remaining -= data.count
            }
            bundles.append(Self(module: module.name, files: files))
        }
        return bundles
    }

    func source(index: Int) -> String {
        ResourceAccessor.source(files: files, index: index)
    }
}
