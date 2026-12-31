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
    let revealID: UUID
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
        if item.isDependency {
            Label(item.name, systemImage: item.children == nil ? "books.vertical" : "shippingbox")
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                .help(item.detail ?? item.name)
                .accessibilityIdentifier("dependency-" + item.name)
                .selectionDisabled()
        } else if item.children != nil && !item.isSource {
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
                Label(item.name, systemImage: item.isManifest ? "shippingbox" : "swift")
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
            .id(SidebarRow.file(tag, item.path))
            .tag(SidebarRow.file(tag, item.path))
            .help(item.path)
            .accessibilityIdentifier("source-" + item.path)
        }
    }
}

struct MacProjectList: View {
    let store: WebProjectStore
    let shelf: MacShelf
    @Binding var selection: String?
    @Binding var showExamples: Bool
    @Binding var search: String
    let studio: Bool
    let outline: MacPackageOutline?
    let savedFile: String?
    let show: (String) -> Void
    let editSaved: (String) -> Void
    let history: (WebProject) -> Void
    let forget: (WebProject) -> Void

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ label: String) -> Bool {
        query.isEmpty || label.localizedStandardContains(query)
    }

    @State private var highlighted: SidebarRow?
    @FocusState private var focused: Bool
    @State private var focusRequest: UUID?

    private struct Destination: Equatable {
        let row: SidebarRow?
        let loaded: Bool
        let reveal: UUID?
        let filter: String
    }

    private var destination: Destination {
        Destination(row: displayed, loaded: outline?.items.isEmpty != true,
                    reveal: shelf.revealID, filter: query)
    }

    private var displayed: SidebarRow? {
        guard let selection else { return nil }
        if let file = outline?.selected { return .file(selection, file) }
        if savedFile == selection { return .file(selection, "App.swift") }
        return .project(selection)
    }

    private var choice: Binding<SidebarRow?> {
        Binding(get: { highlighted }, set: { row in
            guard let row else { return }
            // Selection is a request. A canceled save prompt or an unavailable
            // package must leave the highlight on the editor still in view.
            switch row {
            case .file(let tag, let path):
                if let outline, selection == tag {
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
                            shelf.destination = (id, path)
                            show(id)
                        }
                    }
                }
            case .project(let tag):
                if store.projects.contains(where: { $0.id == tag }) {
                    if savedFile == tag { highlighted = displayed }
                    else { shelf.proceed { editSaved(tag) } }
                } else if tag != selection || savedFile == tag {
                    shelf.proceed {
                        shelf.select(tag) { id in
                            highlighted = row
                            show(id)
                        }
                    }
                } else { highlighted = displayed }
            case .directory: break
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
        let affectsPrevious = (id == MacShelf.orbit && selection == MacShelf.previousOrbit)
            || (id == MacShelf.examples && selection == MacShelf.previousExamples)
        if selection == id || affectsPrevious { shelf.proceed(action) } else { action() }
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
                    PackageBranches(items: nodes, revealed: active?.revealed, request: active?.revealID,
                                    searching: !byTitle) { node in
                        MacSourceRow(item: node, tag: tag, open: active) { item in
                            shelf.revealResource(item, in: tag, store: store)
                        }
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
        if let url = store.orbit {
            package(MacShelf.orbit, "Orbit", "globe.americas")
                .accessibilityIdentifier("open-orbit")
                .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .orbit) }
                .contextMenu {
                    Button("Show in Finder") { shelf.reveal(url) }
                    Button("Save Fresh Copy of Orbit…") { shelf.saveOrbitCopy() }
                        .disabled(shelf.savingOrbit)
                    if selection == MacShelf.orbit, let outline {
                        Button("Refresh Files", action: outline.refresh)
                    }
                    Button("Remove from Sidebar") {
                        removing(MacShelf.orbit) {
                            store.removeOrbit()
                            if store.orbit == nil {
                                shelf.collapse(MacShelf.orbit)
                                shelf.collapse(MacShelf.previousOrbit)
                                if selection == MacShelf.orbit || selection == MacShelf.previousOrbit { show("") }
                            }
                        }
                    }
                }
        }
        if showExamples, let url = store.examples {
            package(MacShelf.examples, "Examples", "shippingbox")
                .accessibilityIdentifier("open-examples")
                .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .examples) }
                .contextMenu {
                    Button("Show in Finder") { shelf.reveal(url) }
                    if selection == MacShelf.examples, let outline {
                        Button("Refresh Files", action: outline.refresh)
                    }
                    Button("Remove from Sidebar") {
                        removing(MacShelf.examples) {
                            showExamples = false
                            shelf.collapse(MacShelf.examples)
                            shelf.collapse(MacShelf.previousExamples)
                            if selection == MacShelf.examples || selection == MacShelf.previousExamples { show("") }
                        }
                    }
                }
        }
        if let previous = store.previousOrbit {
            package(MacShelf.previousOrbit, "Orbit (Previous)", "clock.arrow.circlepath")
                .contextMenu { Button("Show in Finder") { shelf.reveal(previous) } }
        }
        if showExamples, let previous = store.previousExamples {
            package(MacShelf.previousExamples, "Examples (Previous)", "clock.arrow.circlepath")
                .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .previousExamples) }
                .contextMenu { Button("Show in Finder") { shelf.reveal(previous) } }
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
            Label("App.swift", systemImage: "swift").id(SidebarRow.file(project.id, "App.swift")).tag(SidebarRow.file(project.id, "App.swift"))
        } label: {
            Label(project.name, systemImage: "folder")
        }
        .tag(SidebarRow.project(project.id))
        .contextMenu {
            Button("Show Project History") { history(project) }
            Button("Show in Finder") { shelf.reveal(ShakerFiles.url(project.id)) }
            Button("Delete…", role: .destructive) { forget(project) }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: choice) {
                Section("Projects") {
                    builtIns
                    ForEach(shelf.projects) { project in registered(project) }
                    ForEach(store.projects.filter { matches($0.name) }) { project in legacy(project) }
                }
                if let error = store.orbitError { Text("Orbit · " + error).font(.caption) }
                if let error = store.examplesError { Text("Examples · " + error).font(.caption) }
            }
            .listStyle(.sidebar)
            .onAppear { ProjectLaunchProbe.current?.appeared(store) }
            .focused($focused)
            .onChange(of: shelf.revealID) { _, request in
                search = ""
                focusRequest = request
            }
            .task(id: destination) { @MainActor in
                let requested = destination
                guard let row = requested.row else { highlighted = nil; return }
                if case .file(let tag, _) = row, requested.filter.isEmpty {
                    shelf.expanded.insert(tag)
                }
                guard requested.loaded else { return }
                // Let List install the row before assigning the selection.
                await Task.yield()
                guard !Task.isCancelled, destination == requested else { return }
                highlighted = row
                guard case .file = row, requested.filter.isEmpty else { return }
                let requestedFocus = focusRequest != nil && focusRequest == requested.reveal
                if requestedFocus {
                    focused = true
                    focusRequest = nil
                }
                proxy.scrollTo(row, anchor: requestedFocus ? .center : nil)
            }
        }
    }
}
#endif
