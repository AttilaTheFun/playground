import Foundation

/// The package outline is built entirely from the editor's index. A missing
/// draft can therefore stay selectable even when its parent folder is gone.
public struct ProjectTreeItem: Identifiable, Equatable, Sendable {
    private enum Kind: Sendable { case directory, source, resource, dependency }
    private let kind: Kind
    /// Real files keep their exact checkout-relative spelling. An initial
    /// slash reserves a separate ID space for read-only manifest metadata.
    public let path: String
    public var id: String { path }
    public let name: String
    /// nil for leaves, [] for an empty directory. Package.swift stays
    /// selectable as a source even with disclosure children.
    public let children: [ProjectTreeItem]?
    public let detail: String?
    /// Only exact, public GitHub releases offer an explicit download action.
    public private(set) var dependencyPin: DependencyBrowser.Pin?
    public var isResource: Bool { kind == .resource }
    public var isDependency: Bool { kind == .dependency }
    public var isSource: Bool { kind == .source }
    public var isManifest: Bool { isSource && name == "Package.swift" }

    private init(_ kind: Kind, path: String, name: String, children: [ProjectTreeItem]? = nil, detail: String? = nil) {
        self.kind = kind
        self.path = path
        self.name = name
        self.children = children
        self.detail = detail
    }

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

    /// Attach only the declarations of the indexed root manifest. Neither
    /// package locations nor referenced products are checkout paths.
    public static func tree(paths: [String], inventory: PackageInventory? = nil,
                            summary: PackageSummary?, filter: String = "") -> [ProjectTreeItem] {
        guard let summary, !summary.dependencies.isEmpty else {
            return tree(paths: paths, inventory: inventory, filter: filter)
        }
        var items = tree(paths: paths, inventory: inventory)
        if let manifest = items.first, manifest.isManifest, manifest.path == "Package.swift" {
            let packages = summary.dependencies.map { package in
                let path = "/Package.swift/" + package.id
                let products = package.products.map {
                    ProjectTreeItem(.dependency, path: path + "/" + $0, name: $0)
                }
                var item = ProjectTreeItem(.dependency, path: path, name: package.identity,
                                           children: products.isEmpty ? nil : products, detail: package.requirement)
                item.dependencyPin = DependencyBrowser.Pin(package)
                return item
            }
            items[0] = manifest.withChildren(packages)
        }
        return filtered(items, filter: filter)
    }

    private func withChildren(_ items: [ProjectTreeItem]) -> ProjectTreeItem {
        var item = ProjectTreeItem(kind, path: path, name: name, children: items, detail: detail)
        item.dependencyPin = dependencyPin
        return item
    }

    /// A dependency selection is always read-only, even for a file named Package.swift.
    static func dependencyTree(paths: [String], prefix: String) -> [ProjectTreeItem] {
        func readOnly(_ node: ProjectTreeItem) -> ProjectTreeItem {
            ProjectTreeItem(.dependency, path: prefix + node.path, name: node.name,
                            children: node.children?.map(readOnly))
        }
        return tree(paths: paths).map(readOnly)
    }

    /// Search a preloaded tree without rebuilding, sorting or changing IDs.
    public static func filtered(_ tree: [ProjectTreeItem], filter: String) -> [ProjectTreeItem] {
        guard !filter.isEmpty else { return tree }
        return tree.compactMap { item in
            // A trailing slash disambiguates a draft's ID. It isn't part of
            // the directory name, particularly when that folder is empty.
            let path = item.path.hasSuffix("/") ? String(item.path.dropLast()) : item.path
            if matches(path, filter) || item.detail.map({ matches($0, filter) }) == true { return item }
            guard let children = item.children else { return nil }
            let results = filtered(children, filter: filter)
            guard !results.isEmpty else { return nil }
            return item.withChildren(results)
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
            folder.files[name] = ProjectTreeItem(kind, path: path, name: name)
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
                result.append(ProjectTreeItem(.directory, path: id, name: name, children: children))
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
