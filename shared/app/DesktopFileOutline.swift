#if (os(Linux) || os(Windows)) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI

/// Same disclosure state, ordering and manifest metadata as the Mac sidebar.
/// Only Swift sources can replace the active editor.
struct DesktopFileOutline: View {
    typealias Row = ProjectNavigator.Row
    let folder: SwiftPackageFolder
    @Binding var navigator: ProjectNavigator
    @Binding var query: String
    let refresh: () -> Void
    let choose: (String) -> Void

    @State private var tree: [ProjectTreeItem]?
    private var project: String { folder.directory.identity }
    private var filter: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func activate(_ row: Row) {
        navigator.select(row.id)
        if row.isSource, let path = row.id.path { choose(path) }
        else if row.isBranch && filter.isEmpty { navigator.setExpanded(!row.expanded, row.id) }
    }

    private func submit(_ rows: [Row]) {
        // A dependency match also shows Package.swift as its parent.
        // Only an actual source match should open from the search field.
        if let selected = rows.first(where: { $0.id == navigator.focus }) {
            activate(selected)
        } else if let source = rows.first(where: {
            $0.isSource && (filter.isEmpty || $0.item?.path.localizedStandardContains(filter) == true)
        }) {
            activate(source)
        }
    }

    private func move(_ key: ProjectNavigator.Arrow, in rows: [Row], using proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        if let next = navigator.move(key, in: rows) {
            if next.path == nil { navigator.select(rows.first?.id) }
            else { proxy.scrollTo(next) }
        }
        return .handled
    }

    private func note(_ item: ProjectTreeItem) -> String? {
        if item.isResource { return "Read-only" }
        if item.isDependency { return item.detail ?? "Product" }
        if folder.missingDrafts.contains(item.path) { return "Missing · Unsaved" }
        return folder.hasDraft(item.path) ? "Unsaved" : nil
    }

    private func title(_ row: Row, item: ProjectTreeItem) -> some View {
        HStack {
            if row.isBranch && !row.isSource && !item.isDependency {
                Image(systemName: "folder")
            }
            Text(verbatim: row.title).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let note = note(item) {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func label(_ row: Row, item: ProjectTreeItem) -> some View {
        HStack(spacing: 6) {
            if row.isBranch {
                Button {
                    navigator.select(row.id)
                    navigator.setExpanded(!row.expanded, row.id)
                } label: {
                    Image(systemName: row.expanded ? "chevron.down" : "chevron.right")
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .accessibilityLabel((row.expanded ? "Collapse " : "Expand ") + row.title)
                .disabled(!filter.isEmpty)
            } else {
                Color.clear.frame(width: 24, height: 1)
            }
            if row.isSource || (row.isBranch && filter.isEmpty) {
                Button { activate(row) } label: { title(row, item: item) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier((row.isSource ? "source-" : "item-") + item.path)
            } else {
                title(row, item: item)
                    .accessibilityIdentifier("item-" + item.path)
            }
        }
        .padding(.leading, CGFloat(max(0, row.depth - 1)) * 14)
        .padding(.vertical, 4)
        .background(row.id == navigator.focus ? Color.accentColor.opacity(0.13) : Color.clear)
        .help(item.detail ?? item.path)
        .id(row.id)
    }

    var body: some View {
        ScrollViewReader { proxy in
            let rows = Array(navigator.rows(project: project, title: "", tree: tree ?? [], query: filter).dropFirst())
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Find a file or dependency", text: $query).plainTextEntry()
                        .onSubmit { submit(rows) }
                    Button("Refresh Files", action: refresh)
                        .accessibilityIdentifier("refresh-package-files")
                }
                if folder.inventory?.omission != nil {
                    Text("Only Swift files could be listed. Check the number of files and their names.").font(.caption)
                }
                if tree == nil { ProgressView("Reading files…") }
                else if rows.isEmpty { Text("No matching files or dependencies.") }
                List {
                    ForEach(rows) { row in
                        if let item = row.item { label(row, item: item) }
                    }
                }
            }
            .onChange(of: query) { _, _ in navigator.select(nil) }
            .onKeyPress(.return) { submit(rows); return .handled }
            .onKeyPress(.upArrow) { move(.up, in: rows, using: proxy) }
            .onKeyPress(.downArrow) { move(.down, in: rows, using: proxy) }
            .onKeyPress(.leftArrow) { filter.isEmpty ? move(.left, in: rows, using: proxy) : .ignored }
            .onKeyPress(.rightArrow) { filter.isEmpty ? move(.right, in: rows, using: proxy) : .ignored }
            .task {
                let current = folder
                let items = await Task.detached(priority: .userInitiated) {
                    ProjectTreeItem.tree(paths: current.missingDrafts.sorted() + current.paths,
                                         inventory: current.inventory, summary: current.summary)
                }.value
                guard !Task.isCancelled else { return }
                navigator.setExpanded(true, .init(project))
                tree = items
                if let focus = navigator.focus { proxy.scrollTo(focus, anchor: .center) }
            }
        }
    }
}
#endif
