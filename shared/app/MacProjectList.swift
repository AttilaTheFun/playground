#if os(macOS) && canImport(ShakerProjectLibrary)
import Foundation
import ShakerProjectLibrary
import ShakerEditorDescription
import ShakerWorkspace
import SwiftUI

/// Only the open package can have drafts. Closed packages supply a
/// read-only outline of paths and are revalidated when opened.
@MainActor struct MacPackageOutline {
    let tag: String
    let folder: SwiftPackageFolder
    let items: [ProjectTreeItem]
    let selected: String?
    let dirtyFile: String?
    let creative: CreativeSession
    let openEditor: (ProjectContent.Item) -> Void
    let product: String
    let chooseProduct: (String) -> Void
    let choose: (String) -> Void
    let refresh: () -> Void
}

struct MacProjectList: View {
    private typealias ID = ProjectNavigator.ID
    private typealias Row = ProjectNavigator.Row
    let store: WebProjectStore
    let shelf: MacShelf
    @Binding var selection: String?
    @Binding var search: String
    let outline: MacPackageOutline?
    let savedFile: String?
    let show: (String) -> Void
    let editSaved: (String) -> Void
    let history: (WebProject) -> Void
    let forget: (WebProject) -> Void

    @FocusState private var focused: Bool
    @State private var dependency: DependencyBrowser.Pin?
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var rows: [Row] {
        let state = shelf.navigator
        var result = [Row]()
        for project in shelf.projects {
            let tag = MacShelf.tag(project)
            let items = (outline?.tag == tag ? outline?.items : nil) ?? shelf.index[tag] ?? []
            result += state.rows(project: tag, title: project.name, tree: items, query: query)
        }
        for project in store.projects {
            result += state.rows(project: project.id, title: project.name,
                                 tree: ProjectTreeItem.tree(paths: ["App.swift"]), query: query)
        }
        return result
    }

    private var displayed: ID? {
        guard let selection else { return nil }
        if let path = outline?.selected { return ID(selection, path) }
        if savedFile == selection { return ID(selection, "App.swift") }
        return ID(selection)
    }

    private func select(_ row: Row, opening: Bool = false) {
        let key = row.id
        let tag = key.project
        shelf.navigator.select(key)
        // Arrowing over a group never replaces the document or the list.
        // Clicking a file opens it while the keyboard stays in the list.
        if row.isBranch && !row.isSource && !opening { return }
        if row.item?.isResource == true || row.item?.isDependency == true { return }
        if let current = outline, tag == selection, let path = key.path {
            current.choose(path)
        } else if store.projects.contains(where: { $0.id == tag }) {
            if savedFile != tag { shelf.proceed { editSaved(tag) } }
        } else if row.item == nil || row.isSource {
            shelf.proceed {
                shelf.select(tag) { id in
                    // Opening a file in a closed project is an explicit
                    // Files selection, even if its default is Content.
                    if key.path != nil { shelf.navigators[id] = .files }
                    shelf.destination = key.path.map { (id, $0) }
                    show(id)
                }
            }
        }
    }

    private func setExpanded(_ open: Bool, _ row: Row) {
        shelf.navigator.setExpanded(open, row: row)
        guard row.item == nil else { return }
        let tag = row.id.project
        guard tag.hasPrefix("/package/") else { return }
        if open, outline?.tag != tag { shelf.browse(tag, store: store) }
        else if !open && !row.filtered { shelf.collapse(tag, keepIndex: tag == selection) }
    }

    private func move(_ arrow: ProjectNavigator.Arrow, _ rows: [Row], _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let previous = shelf.navigator.focus
        guard let next = shelf.navigator.move(arrow, in: rows),
              let row = rows.first(where: { $0.id == next }) else { return .handled }
        if previous != next { select(row) }
        else if row.isBranch, row.expanded != shelf.navigator.isExpanded(row) {
            setExpanded(!row.expanded, row)
        }
        proxy.scrollTo(next)
        return .handled
    }

    private func symbol(_ row: Row) -> String {
        guard let item = row.item else { return "shippingbox" }
        if item.isDependency { return item.children == nil ? "books.vertical" : "shippingbox" }
        if item.isManifest { return "shippingbox" }
        if item.isSource { return "swift" }
        if item.children != nil { return "folder" }
        switch (item.name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "webp", "heic", "svg": return "photo"
        case "mp3", "wav", "aif", "aiff", "m4a", "mid", "midi": return "waveform"
        case "mp4", "mov", "webm": return "film"
        case "obj", "usdz", "glb", "stl": return "cube"
        case "json", "plist", "md", "txt": return "doc.text"
        default: return "doc"
        }
    }

    @ViewBuilder private func menu(_ row: Row) -> some View {
        let tag = row.id.project
        if let item = row.item {
            if item.isSource, let active = outline, active.tag == tag,
               active.creative.content?.items(in: item.path).isEmpty == false {
                Menu("Open With") {
                    CreativeOptions(session: active.creative, path: item.path, open: active.openEditor)
                }
            }
            if let pin = item.dependencyPin {
                Button("Browse Dependency…") { dependency = pin }
            }
            if item.isResource {
                Button("Show in Finder") { shelf.revealResource(item, in: tag, store: store) }
            }
        } else if let project = shelf.projects.first(where: { MacShelf.tag($0) == tag }) {
            if let directory = project.directory { Button("Show in Finder") { shelf.reveal(directory) } }
            if selection == tag, let outline { Button("Refresh Files", action: outline.refresh) }
            Button("Choose Folder Again…") { shelf.open(relink: project, store: store, apply: show) }
            Button("Remove from Sidebar") {
                let remove = {
                    shelf.remove(project) { if selection == tag { show("") } }
                }
                if selection == tag { shelf.proceed(remove) } else { remove() }
            }
        } else if let project = store.projects.first(where: { $0.id == tag }) {
            Button("Show Project History") { history(project) }
            Button("Show in Finder") { shelf.reveal(ShakerFiles.url(project.id)) }
            Button("Delete…", role: .destructive) { forget(project) }
        }
    }

    private func label(_ row: Row) -> some View {
        HStack(spacing: 5) {
            if row.isBranch {
                Button {
                    setExpanded(!row.expanded, row)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(row.expanded ? 90 : 0))
                        .frame(width: 14, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((row.expanded ? "Collapse " : "Expand ") + row.title)
            } else {
                Color.clear.frame(width: 14, height: 1)
            }
            Label(row.title, systemImage: symbol(row))
                .fontWeight(row.id == displayed ? .semibold : .regular)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(row.item?.isDependency == true ? .secondary : .primary)
            if let pin = row.item?.dependencyPin {
                Spacer()
                Button { dependency = pin } label: { Image(systemName: "arrow.down.circle") }
                    .buttonStyle(.borderless)
                    .help("Browse " + pin.repository + " at " + pin.version)
                    .accessibilityLabel("Browse \(pin.repository) \(pin.version)")
                    .accessibilityIdentifier("browse-dependency-" + pin.id)
            }
            if let item = row.item, let outline, outline.tag == row.id.project {
                if outline.folder.missingDrafts.contains(item.path) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle").accessibilityLabel("Missing")
                } else if outline.folder.hasDraft(item.path) || outline.dirtyFile == item.path {
                    Spacer()
                    Image(systemName: "circle.fill").font(.caption2).accessibilityLabel("Unsaved")
                }
            }
        }
        .padding(.leading, CGFloat(row.depth * 13))
        .contentShape(Rectangle())
        .help(row.item?.detail ?? row.id.path ?? row.title)
        .accessibilityIdentifier((row.item == nil ? "package-" : row.isSource ? "source-" : "item-") + (row.id.path ?? row.title))
        .contextMenu { menu(row) }
        .onAppear {
            if row.item == nil, let examples = store.examples,
               shelf.projects.contains(where: { $0.path == examples.path && MacShelf.tag($0) == row.id.project }) {
                ProjectLaunchProbe.current?.appeared(store, row: .examples)
            }
        }
    }

    private func follow(_ key: ID?, in proxy: ScrollViewProxy) {
        guard let key, query.isEmpty, shelf.revealID == nil else { return }
        // A finishing scan must not steal focus after the arrow key has
        // already taken the user to another row.
        if focused, let current = shelf.navigator.focus, current != key { return }
        shelf.navigator.reveal(key)
        Task { @MainActor in
            await Task.yield()
            guard shelf.navigator.focus == key, shelf.revealID == nil else { return }
            proxy.scrollTo(key)
        }
    }

    private var navigator: Binding<EditorConfiguration.Navigator> {
        Binding(get: {
            if let selection, let saved = shelf.navigators[selection] { return saved }
            return outline?.creative.content?.configuration.navigator ?? .files
        }, set: { next in
            guard let selection else { return }
            shelf.navigators[selection] = next
            if next == .files, let current = displayed {
                shelf.navigator.reveal(current)
                shelf.revealID = UUID()
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            if outline != nil { ContentNavigationMode(value: navigator) }
            if let outline, navigator.wrappedValue == .content {
                contentList(outline)
            } else { fileList }
        }
    }

    private func selectProject(_ tag: String) {
        guard tag != selection else { return }
        shelf.proceed { shelf.select(tag, apply: show) }
    }

    private func contentList(_ active: MacPackageOutline) -> some View {
        List {
            Section("Projects") {
                ForEach(shelf.projects, id: \.id) { project in
                    let tag = MacShelf.tag(project)
                    Button { selectProject(tag) } label: {
                        HStack {
                            Label(project.name, systemImage: "shippingbox")
                                .fontWeight(tag == selection ? .semibold : .regular)
                            Spacer()
                            if tag == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("package-" + project.name)
                    .onAppear {
                        if project.path == store.examples?.path { ProjectLaunchProbe.current?.appeared(store, row: .examples) }
                    }
                    .contextMenu {
                        Button("Show Files") {
                            shelf.navigators[tag] = .files
                            selectProject(tag)
                        }
                        Button("Show in Finder") { if let url = project.directory { shelf.reveal(url) } }
                        Button("Remove from Sidebar") {
                            let remove = { shelf.remove(project) { if selection == tag { show("") } } }
                            if selection == tag { shelf.proceed(remove) } else { remove() }
                        }
                    }
                }
                ForEach(store.projects, id: \.id) { project in
                    Button { shelf.proceed { editSaved(project.id) } } label: {
                        Label(project.name, systemImage: "doc")
                    }.buttonStyle(.plain)
                }
            }
            CreativeDocuments(session: active.creative, query: query, open: active.openEditor)
            if let products = active.folder.summary?.products, !products.isEmpty, active.creative.showsSource {
                Section("Products") {
                    ForEach(products.filter { query.isEmpty || $0.name.localizedStandardContains(query) }) { product in
                        Button { active.chooseProduct(product.name) } label: {
                            HStack {
                                Label(ProjectContent.displayName(product.name),
                                      systemImage: product.kind == .executable ? "app" : "books.vertical")
                                Spacer()
                                if product.name == active.product { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("content-product-" + product.name)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var fileList: some View {
        let visible = rows
        let choice = Binding<ID?>(get: { shelf.navigator.focus }, set: { id in
            guard let id, let target = visible.first(where: { $0.id == id }) else { return }
            select(target)
        })
        return ScrollViewReader { proxy in
            List(selection: choice) {
                Section("Projects") {
                    ForEach(visible) { row in
                        label(row).tag(row.id).id(row.id)
                        if row.item == nil && row.expanded {
                            if let error = shelf.indexError[row.id.project] {
                                Text(error).font(.caption).foregroundStyle(.secondary).selectionDisabled()
                            }
                            if shelf.omissions[row.id.project] != nil {
                                Text("Only Swift files could be listed. Check the number of files and their names.")
                                    .font(.caption).foregroundStyle(.secondary).selectionDisabled()
                            }
                        }
                    }
                }
                if let error = store.examplesError { Text("Examples · " + error).font(.caption) }
            }
            .listStyle(.sidebar)
            .sheet(item: $dependency) { pin in
                DependencyBrowserView(pin: pin).frame(minWidth: 730, minHeight: 510)
            }
            .focused($focused)
            .onChange(of: query, initial: true) { _, _ in shelf.navigator.clearSearchDisclosure() }
            .onKeyPress(.upArrow) { move(.up, visible, proxy) }
            .onKeyPress(.downArrow) { move(.down, visible, proxy) }
            .onKeyPress(.leftArrow) { move(.left, visible, proxy) }
            .onKeyPress(.rightArrow) { move(.right, visible, proxy) }
            .onKeyPress(.return) {
                guard let row = visible.first(where: { $0.id == shelf.navigator.focus }) else { return .ignored }
                if let pin = row.item?.dependencyPin { dependency = pin }
                else if row.isBranch && !row.isSource { setExpanded(!row.expanded, row) }
                else { select(row, opening: true) }
                return .handled
            }
            .onAppear { ProjectLaunchProbe.current?.appeared(store) }
            .onChange(of: displayed, initial: true) { _, item in follow(item, in: proxy) }
            .onChange(of: shelf.revealID, initial: true) { _, request in
                if request != nil { search = "" }
            }
            // Reveal can switch Content to Files, reopen a hidden sidebar
            // or dismiss Quick Open. Wait for the unfiltered List to mount.
            .task(id: query.isEmpty ? shelf.revealID : nil) { @MainActor in
                guard let request = shelf.revealID, query.isEmpty else { return }
                let target = shelf.navigator.focus
                await Task.yield()
                guard !Task.isCancelled, shelf.revealID == request else { return }
                shelf.revealID = nil
                guard let target, target == shelf.navigator.focus, target.project == selection else { return }
                focused = true
                proxy.scrollTo(target, anchor: .center)
            }
        }
    }
}
#endif
