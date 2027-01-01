import Foundation

/// File selection and disclosure are independent of the active document.
/// A project, folder or dependency can have focus without opening a file.
public struct ProjectNavigator: Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let project: String
        public let path: String?
        public init(_ project: String, _ path: String? = nil) {
            self.project = project
            self.path = path
        }
    }

    public struct Row: Identifiable, Sendable {
        public let id: ID
        public let parent: ID?
        public let title: String
        public let item: ProjectTreeItem?
        public let depth: Int
        public let expanded: Bool
        public let filtered: Bool
        public var isBranch: Bool { item == nil || item?.children != nil }
        public var isSource: Bool { item?.isSource == true }
    }

    public enum Arrow: Sendable { case left, right, up, down }
    public private(set) var focus: ID?
    public private(set) var expanded: Set<ID> = []
    private var searchDisclosure: [ID: Bool] = [:]
    public init() {}

    public mutating func select(_ id: ID?) { focus = id }

    public mutating func setExpanded(_ isExpanded: Bool, _ id: ID) {
        if isExpanded { expanded.insert(id) }
        else {
            expanded.remove(id)
            focusParent(id)
        }
    }

    /// Filtering reveals ancestors, but a user can still close them and
    /// move up the tree without altering the unfiltered disclosure state.
    public mutating func clearSearchDisclosure() { searchDisclosure.removeAll() }

    public mutating func setExpanded(_ open: Bool, row: Row) {
        guard row.filtered else { setExpanded(open, row.id); return }
        searchDisclosure[row.id] = open
        if !open { focusParent(row.id) }
    }

    public func isExpanded(_ row: Row) -> Bool {
        row.filtered ? searchDisclosure[row.id] ?? row.expanded : expanded.contains(row.id)
    }

    private mutating func focusParent(_ id: ID) {
        if let child = focus, child.project == id.project, let path = child.path,
           id.path == nil || path.hasPrefix((id.path ?? "") + "/") ||
           (id.path == "Package.swift" && path.hasPrefix("/Package.swift/")) { focus = id }
    }

    public mutating func reveal(_ id: ID) {
        focus = id
        guard let path = id.path else { return }
        expanded.insert(ID(id.project))
        if path.hasPrefix("/Package.swift/") { expanded.insert(ID(id.project, "Package.swift")) }
        for offset in path.indices where path[offset] == "/" && offset != path.startIndex {
            expanded.insert(ID(id.project, String(path[..<offset])))
        }
    }

    public func rows(project: String, title: String, tree: [ProjectTreeItem], query: String = "") -> [Row] {
        let match = query.isEmpty || title.localizedStandardContains(query)
        let nodes = match ? tree : ProjectTreeItem.filtered(tree, filter: query)
        guard match || !nodes.isEmpty else { return [] }
        let root = ID(project)
        let filtered = !query.isEmpty
        func disclosed(_ key: ID, reveal: Bool) -> Bool {
            if filtered, let open = searchDisclosure[key] { return open }
            return expanded.contains(key) || (filtered && reveal)
        }
        // A matching closed project still needs its disclosure control
        // to request the initial scan. Searching must not read it eagerly.
        let open = disclosed(root, reveal: !nodes.isEmpty)
        var result = [Row(id: root, parent: nil, title: title, item: nil, depth: 0, expanded: open, filtered: filtered)]
        func visit(_ items: [ProjectTreeItem], parent: ID, depth: Int) {
            for node in items {
                let key = ID(project, node.path)
                let visible = node.children != nil && disclosed(key, reveal: !match)
                result.append(Row(id: key, parent: parent, title: node.name, item: node, depth: depth,
                                  expanded: visible, filtered: filtered))
                if visible, let children = node.children { visit(children, parent: key, depth: depth + 1) }
            }
        }
        if open { visit(nodes, parent: root, depth: 1) }
        return result
    }

    @discardableResult
    public mutating func move(_ direction: Arrow, in rows: [Row]) -> ID? {
        guard let index = rows.firstIndex(where: { $0.id == focus }) else {
            focus = direction == .up ? rows.last?.id : rows.first?.id
            return focus
        }
        let row = rows[index]
        switch direction {
        case .up:
            if index > 0 { focus = rows[index - 1].id }
        case .down:
            if index + 1 < rows.count { focus = rows[index + 1].id }
        case .left:
            if row.expanded { setExpanded(false, row: row) }
            else if let parent = row.parent { focus = parent }
        case .right:
            if row.isBranch, !row.expanded { setExpanded(true, row: row) }
            else if index + 1 < rows.count, rows[index + 1].parent == row.id { focus = rows[index + 1].id }
        }
        return focus
    }
}
