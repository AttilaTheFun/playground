#if os(macOS) && canImport(ShakerProjectLibrary)
import Foundation
import ShakerProjectLibrary
import ShakerWorkspace
import SwiftUI

/// Only the open package can have drafts. Closed packages supply a
/// read-only outline of paths and are revalidated when opened.
@MainActor struct MacPackageOutline {
    let folder: SwiftPackageFolder
    let items: [ProjectTreeItem]
    let selected: String?
    let revealed: String?
    let dirtyFile: String?
    let choose: (String) -> Void
    let refresh: () -> Void
}

private enum SidebarRow: Hashable {
    case project(String)
    case file(String, String)
    case directory(String, String)
}

private struct MacSourceRow: View {
    let item: ProjectTreeItem
    let tag: String
    let open: MacPackageOutline?
    let reveal: (ProjectTreeItem) -> Void

    private var symbol: String {
        switch (item.name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "webp", "heic", "svg": "photo"
        case "mp3", "wav", "aif", "aiff", "m4a", "mid", "midi": "waveform"
        case "mp4", "mov", "webm": "film"
        case "obj", "usdz", "glb", "stl": "cube"
        case "json", "plist", "md", "txt": "doc.text"
        default: "doc"
        }
    }

    var body: some View {
        if item.children != nil {
            Label(item.name, systemImage: "folder")
                .lineLimit(1).help(item.path)
                .tag(SidebarRow.directory(tag, item.path))
        } else if item.isResource {
            Label(item.name, systemImage: symbol)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(item.path)
                .accessibilityIdentifier("resource-" + item.path)
                .selectionDisabled()
                .contextMenu {
                    Button("Show in Finder") { reveal(item) }
                }
        } else {
            HStack {
                Label(item.name, systemImage: item.name == "Package.swift" ? "shippingbox" : "swift")
                    .lineLimit(1).truncationMode(.middle)
                    .fontWeight(open?.selected == item.path ? .semibold : .regular)
                if let open {
                    if open.folder.missingDrafts.contains(item.path) {
                        Spacer()
                        Image(systemName: "exclamationmark.triangle").accessibilityLabel("Missing")
                    } else if open.folder.hasDraft(item.path) || open.dirtyFile == item.path {
                        Spacer()
                        Image(systemName: "circle.fill").font(.caption2).accessibilityLabel("Unsaved")
                    }
                }
            }
            .tag(SidebarRow.file(tag, item.path))
            .help(item.path)
            .accessibilityIdentifier("source-" + item.path)
        }
    }
}

/// OutlineGroup manages ordinary branches. Only the parents of the initial
/// file and search matches start disclosed, so it's in view
/// when opening a file inside a large checkout.
private struct MacSourceBranches: View {
    let items: [ProjectTreeItem]
    let tag: String
    let open: MacPackageOutline?
    let searching: Bool
    let reveal: (ProjectTreeItem) -> Void

    var body: some View {
        ForEach(items) { item in
            if let children = item.children,
               searching || open?.revealed?.hasPrefix(item.path + "/") == true {
                RevealedDirectory {
                    MacSourceBranches(items: children, tag: tag, open: open, searching: searching, reveal: reveal)
                } label: {
                    MacSourceRow(item: item, tag: tag, open: open, reveal: reveal)
                }
            } else if item.children != nil {
                OutlineGroup(item, children: \.children) { node in
                    MacSourceRow(item: node, tag: tag, open: open, reveal: reveal)
                }
            } else {
                MacSourceRow(item: item, tag: tag, open: open, reveal: reveal)
            }
        }
    }
}

private struct RevealedDirectory<Content: View, Label: View>: View {
    @State private var expanded = true
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Label

    var body: some View {
        DisclosureGroup(isExpanded: $expanded, content: content, label: label)
    }
}

struct MacProjectList: View {
    let store: WebProjectStore
    let shelf: MacShelf
    @Binding var selection: String?
    @Binding var showExamples: Bool
    let search: String
    let studio: Bool
    let outline: MacPackageOutline?
    let savedFile: String?
    let show: (String) -> Void
    let editSaved: (String) -> Void
    let forget: (WebProject) -> Void

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ label: String) -> Bool {
        query.isEmpty || label.localizedStandardContains(query)
    }

    @State private var highlighted: SidebarRow?

    private var displayed: SidebarRow? {
        guard let selection else { return nil }
        if let file = outline?.selected { return .file(selection, file) }
        if savedFile == selection { return .file(selection, "App.swift") }
        return .project(selection)
    }

    private var choice: Binding<SidebarRow?> {
        Binding(get: { highlighted }, set: { row in
            guard let row else { highlighted = nil; return }
            // Selection is a request. A canceled save prompt or an unavailable
            // package must leave the highlight on the editor still in view.
            switch row {
            case .file(let tag, let path):
                if let outline, selection == tag {
                    highlighted = row
                    outline.choose(path)
                } else if store.projects.contains(where: { $0.id == tag }) {
                    if savedFile == tag {
                        highlighted = row
                    } else {
                        shelf.proceed {
                            highlighted = row
                            editSaved(tag)
                        }
                    }
                } else {
                    shelf.proceed {
                        shelf.select(tag) { id in
                            highlighted = row
                            shelf.destination = (id, path)
                            show(id)
                        }
                    }
                }
            case .project(let tag):
                if tag != selection || savedFile == tag {
                    shelf.proceed {
                        shelf.select(tag) { id in
                            highlighted = row
                            show(id)
                        }
                    }
                } else { highlighted = row }
            case .directory: highlighted = row
            }
        })
    }

    private func expansion(_ tag: String, package: Bool) -> Binding<Bool> {
        Binding(get: { shelf.expanded.contains(tag) || (!query.isEmpty && shelf.index[tag] != nil) },
                set: { expand in
            if expand {
                shelf.expanded.insert(tag)
                if package && tag != selection { shelf.browse(tag, store: store) }
            } else {
                shelf.collapse(tag, keepIndex: tag == selection && outline != nil)
            }
        })
    }

    private func removing(_ id: String, action: @escaping () -> Void) {
        if selection == id { shelf.proceed(action) } else { action() }
    }

    private func resourceNotice(_ reason: PackageInventory.Omission) -> String {
        switch reason {
        case .tooLarge: "Showing Swift files only. This project has too many other items to list."
        case .ambiguousName: "Showing Swift files only. Some resource names look identical."
        }
    }

    @ViewBuilder private func package(_ tag: String, _ title: String, _ symbol: String) -> some View {
        let active = selection == tag ? outline : nil
        let items = active?.items ?? shelf.index[tag]
        let byTitle = matches(title)
        let nodes = byTitle ? items : items.map { ProjectTreeItem.filtered($0, filter: query) }
        if byTitle || nodes?.isEmpty == false {
            DisclosureGroup(isExpanded: expansion(tag, package: true)) {
                if let message = shelf.indexError[tag], active == nil {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                } else if let nodes {
                    if query.isEmpty, let omission = shelf.omissions[tag] {
                        Text(resourceNotice(omission)).font(.caption).foregroundStyle(.secondary)
                    }
                    MacSourceBranches(items: nodes, tag: tag, open: active, searching: !byTitle) { item in
                        shelf.revealResource(item, in: tag, store: store)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            } label: {
                Label(title, systemImage: symbol)
                    .fontWeight(selection == tag ? .semibold : .regular)
                    .lineLimit(1)
            }
            .tag(SidebarRow.project(tag))
        }
    }

    @ViewBuilder private var builtIns: some View {
        if showExamples, let url = store.examples {
            package(MacShelf.examples, "Examples", "shippingbox")
                .accessibilityIdentifier("open-examples")
                .contextMenu {
                    Button("Show in Finder") { shelf.reveal(url) }
                    if selection == MacShelf.examples, let outline {
                        Button("Refresh Files", action: outline.refresh)
                    }
                    Button("Remove from Sidebar") {
                        removing(MacShelf.examples) {
                            showExamples = false
                            shelf.collapse(MacShelf.examples)
                            if selection == MacShelf.examples { show("") }
                        }
                    }
                }
        }
        if studio && matches("3D Studio") {
            Label("3D Studio", systemImage: "cube.transparent")
                .tag(SidebarRow.project("/studio")).accessibilityIdentifier("open-studio")
        }
    }

    private func registered(_ project: ProjectLibrary.Project) -> some View {
        let tag = MacShelf.tag(project)
        return package(tag, project.name, "shippingbox")
            .contextMenu {
                if let directory = project.directory {
                    Button("Show in Finder") { shelf.reveal(directory) }
                }
                if selection == tag, let outline { Button("Refresh Files", action: outline.refresh) }
                Button("Choose Folder Again…") { shelf.open(relink: project, store: store, apply: show) }
                Button("Remove from Sidebar") {
                    removing(tag) {
                        shelf.remove(project) { if selection == tag { show("") } }
                    }
                }
            }
    }

    private func legacy(_ project: WebProject) -> some View {
        DisclosureGroup(isExpanded: expansion(project.id, package: false)) {
            Label("App.swift", systemImage: "swift").tag(SidebarRow.file(project.id, "App.swift"))
        } label: {
            Label(project.name, systemImage: "folder")
        }
        .tag(SidebarRow.project(project.id))
        .contextMenu {
            Button("Show in Finder") { shelf.reveal(ShakerFiles.url(project.id)) }
            Button("Delete…", role: .destructive) { forget(project) }
        }
    }

    var body: some View {
        List(selection: choice) {
            Section("Projects") {
                builtIns
                ForEach(shelf.projects) { project in registered(project) }
                ForEach(store.projects.filter { matches($0.name) }) { project in legacy(project) }
            }
            if let error = store.examplesError { Text("Examples · " + error).font(.caption) }
        }
        .listStyle(.sidebar)
        // Let the outline own keyboard focus. Programmatically selecting the
        // first file during insertion leaves a floating selection over other
        // rows on macOS. The open document is indicated separately in bold.
        .onChange(of: displayed) { _, row in
            if highlighted != row { highlighted = nil }
        }
        .onChange(of: outline != nil, initial: true) { _, opened in
            if opened, let selection { shelf.expanded.insert(selection) }
            else if let savedFile { shelf.expanded.insert(savedFile) }
        }
        .safeAreaInset(edge: .bottom) {
            if DesktopAgentAccess.shared.enabled {
                Button("MCP On · Disconnect") { DesktopAgentAccess.shared.disconnect() }
                    .accessibilityIdentifier("mcp-stop").padding(5)
            }
        }
    }
}
#endif
