import Foundation

/// The package outline is built entirely from the editor's index. A missing
/// draft can therefore stay selectable even when its parent folder is gone.
public struct ProjectTreeItem: Identifiable, Equatable, Sendable {
    public let path: String
    public var id: String { path }
    public let name: String
    /// nil for files, [] for an empty directory.
    public let children: [ProjectTreeItem]?
    /// Resource leaves are for display only. They cannot be opened as sources.
    public let isResource: Bool

    /// Match the whole relative path so a folder match includes its contents
    /// and a filename match keeps the chain of folders leading to it.
    public static func tree(paths: [String], filter: String = "") -> [ProjectTreeItem] {
        tree(paths: paths, inventory: nil, filter: filter)
    }

    /// Pass the inventory only for a full checkout outline. Product views use
    /// their existing Swift paths and omit the separate resource inventory.
    public static func tree(paths: [String], inventory: PackageInventory?, filter: String = "") -> [ProjectTreeItem] {
        let root = Directory()
        for path in paths where matches(path, filter) { root.insert(path, as: .source) }
        if let inventory {
            for path in inventory.directories where matches(path, filter) { root.insert(path, as: .directory) }
            for path in inventory.resourcePaths where matches(path, filter) { root.insert(path, as: .resource) }
        }
        // A filtered-out draft still owns its ID. Otherwise the folder that
        // replaced it could inherit the selection while searching its files.
        let reserved = filter.isEmpty || root.folders.isEmpty ? [] : Set(paths)
        return root.items(prefix: "", reserved: reserved)
    }

    /// Search a preloaded tree without rebuilding, sorting or changing IDs.
    public static func filtered(_ tree: [ProjectTreeItem], filter: String) -> [ProjectTreeItem] {
        guard !filter.isEmpty else { return tree }
        return tree.compactMap { item in
            // A trailing slash disambiguates a draft's ID. It isn't part of
            // the directory name, particularly when that folder is empty.
            let path = item.path.hasSuffix("/") ? String(item.path.dropLast()) : item.path
            if matches(path, filter) { return item }
            guard let children = item.children else { return nil }
            let results = filtered(children, filter: filter)
            guard !results.isEmpty else { return nil }
            return ProjectTreeItem(path: item.path, name: item.name, children: results, isResource: false)
        }
    }

    private static func matches(_ path: String, _ filter: String) -> Bool {
        filter.isEmpty || path.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Mutable only while building the outline. Group siblings in one pass,
    /// then sort each directory once before returning immutable items.
    private final class Directory {
        var folders: [String: Directory] = [:]
        var files: [String: ProjectTreeItem] = [:]

        enum Kind { case directory, source, resource }

        func insert(_ path: String, as kind: Kind) {
            // SwiftPackageFolder indexes up to 64 directory levels and a file.
            let parts = path.utf8.split(separator: 47, maxSplits: 65, omittingEmptySubsequences: false)
            guard let last = parts.last, parts.count <= (kind == .directory ? 64 : 65), !path.utf8.contains(0),
                  parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) })
            else { return }

            var folder = self
            for part in parts.dropLast(kind == .directory ? 0 : 1) {
                let name = String(decoding: part, as: UTF8.self)
                if let next = folder.folders[name] {
                    folder = next
                } else {
                    let next = Directory()
                    folder.folders[name] = next
                    folder = next
                }
            }
            guard kind != .directory else { return }
            let name = String(decoding: last, as: UTF8.self)
            folder.files[name] = ProjectTreeItem(path: path, name: name, children: nil, isResource: kind == .resource)
        }

        func items(prefix: String, reserved: Set<String>) -> [ProjectTreeItem] {
            var result: [ProjectTreeItem] = []
            result.reserveCapacity(files.count + folders.count)
            let manifest = prefix.isEmpty ? files["Package.swift"] : nil
            if let manifest { result.append(manifest) }
            for (name, folder) in folders.sorted(by: { Self.ordered($0.key, $1.key) }) {
                let path = prefix + name
                // A new checkout can replace a missing draft with a same-named
                // folder. Keep the draft's exact path and distinguish the IDs.
                let id = files[name] != nil || reserved.contains(path) ? path + "/" : path
                let children = folder.items(prefix: path + "/", reserved: reserved)
                result.append(ProjectTreeItem(path: id, name: name, children: children, isResource: false))
            }
            for file in files.values.sorted(by: { Self.ordered($0.name, $1.name) }) {
                if file.path != manifest?.path { result.append(file) }
            }
            return result
        }

        static func ordered(_ lhs: String, _ rhs: String) -> Bool {
            let order = lhs.compare(rhs, options: [.numeric, .caseInsensitive, .diacriticInsensitive])
            if order == .orderedSame { return lhs.utf8.lexicographicallyPrecedes(rhs.utf8) }
            return order == .orderedAscending
        }
    }
}
