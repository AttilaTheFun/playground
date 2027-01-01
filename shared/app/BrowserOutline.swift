#if os(WASI) || os(Android)
import SwiftUI

private extension BrowserFolder {
    var selectedFolders: Set<String> {
        var result = Set<String>()
        var prefix = ""
        for part in path.split(separator: "/").dropLast() {
            prefix += part + "/"
            result.insert(prefix)
        }
        return result
    }

    func rowID(_ slot: Int) -> String { id + "-row-" + String(slot) }
}

struct BrowserFolderRow: View {
    let folder: BrowserFolder
    let name: String
    let selected: Bool
    let show: () -> Void
    let delete: () -> Void
    @State private var expanded = false
    @State private var reading = false
    @State private var folders = Set<String>()

    var body: some View {
        ScrollViewReader { reader in
            DisclosureGroup(isExpanded: Binding(get: { expanded }, set: { value in
                expanded = value
                // On compact screens the detail view does not exist until
                // the user opens a document. Index on first expansion too.
                if value, !reading, folder.text == nil, !folder.items.isEmpty {
                    reading = true
                    Task { @MainActor in
                        await folder.select(folder.selected, waitForIndex: true)
                        reading = false
                    }
                }
            })) {
                if reading {
                    ProgressView("Reading content…")
                } else {
                    BrowserNavigator(folder: folder, selected: selected, folders: $folders, inspect: show) { slot in
                        Task { @MainActor in
                            // A paused draft blocks replacing the selected file,
                            // but the project must still open on that draft so
                            // its recovery controls remain reachable.
                            if await folder.select(slot) || folder.error != nil { show() }
                        }
                    }
                }
                if folder.items.isEmpty { Text(folder.error ?? "").font(.footnote) }
            } label: {
                Label(name, systemImage: "folder").lineLimit(1)
                    .branchIdentifier(folder.id, open: expanded)
            }
            #if os(Android)
            .contextMenu { Button("Delete Project Copy", role: .destructive, action: delete) }
            #else
            .contextMenu { Button("Delete Browser Copy", role: .destructive, action: delete) }
            #endif
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", role: .destructive, action: delete)
            }
            .onAppear { if selected { reveal(reader) } }
            .onChange(of: selected) { value in if value { reveal(reader) } }
            .onChange(of: folder.selected) { _ in if selected { reveal(reader) } }
            .onChange(of: folder.reveal) { _ in
                guard selected else { return }
                reveal(reader)
                #if os(WASI)
                BrowserProjectHost.service?.revealFile(folder: folder.id, slot: Int32(folder.selected), compact: false)
                #endif
            }
        }
        .id("sidebar-" + folder.id)
    }

    private func reveal(_ reader: ScrollViewProxy) {
        expanded = true
        folders.formUnion(folder.selectedFolders)
        reader.scrollTo(folder.rowID(folder.selected))
    }
}

/// A compact split only shows one column at a time. Reveal the same file
/// tree without navigating away from the editor or reloading its draft.
struct BrowserProjectFiles: View {
    let folder: BrowserFolder
    let close: () -> Void
    @State private var folders: Set<String>

    init(folder: BrowserFolder, close: @escaping () -> Void) {
        self.folder = folder
        self.close = close
        _folders = State(initialValue: folder.selectedFolders)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                List {
                    BrowserNavigator(folder: folder, selected: true, folders: $folders, inspect: close) { slot in
                        close()
                        guard slot != folder.selected || folder.inspecting != nil else { return }
                        Task { @MainActor in await folder.select(slot) }
                    }
                }
                .onAppear {
                    reader.scrollTo(folder.rowID(folder.selected))
                    #if os(WASI)
                    BrowserProjectHost.service?.revealFile(folder: folder.id, slot: Int32(folder.selected), compact: true)
                    #endif
                }
            }
            .id("files-" + folder.id)
            .navigationTitle("Project Files")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
            }
        }
    }
}

private struct BrowserNavigator: View {
    let folder: BrowserFolder
    let selected: Bool
    @Binding var folders: Set<String>
    let inspect: () -> Void
    let open: (Int) -> Void

    var body: some View {
        if folder.hasContent {
            Picker("Navigator", selection: Binding(get: { folder.showContent }, set: folder.useContent)) {
                Text("Content").tag(true)
                Text("Files").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("navigator-representation")
            .padding(.vertical, 5)
        }
        if let content = folder.content, folder.showContent {
            if !content.entries.isEmpty {
                heading("Editors")
            }
            ForEach(content.entries) { site in
                Button {
                    Task { @MainActor in
                        await folder.inspect(site)
                        inspect()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: site.symbol)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: site.name)
                                .foregroundColor(selected && folder.inspecting == site.id ? .accentColor : .primary)
                                .lineLimit(1)
                            Text(site.editor).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("content-" + site.id)
                .help("\(site.path) · Line \(site.line)")
                .disabled(folder.writingContent)
                .contextMenu {
                    if content.configuration.allowsSource, let slot = folder.paths.firstIndex(of: site.path) {
                        Button("Swift Source") { open(slot) }
                    }
                    if content.configuration.allowsSource, let declaration = site.declaration, let slot = folder.paths.firstIndex(of: declaration.path) {
                        Button("Show Declaration") { open(slot) }
                    }
                }
            }
            if content.configuration.allowsSource, let package = folder.package, !package.products.isEmpty {
                heading("Products")
                ForEach(package.products.sorted { $0.name.lowercased() < $1.name.lowercased() }) { product in
                    Button {
                        guard folder.chooseProduct(product.name) else { return }
                        if let slot = folder.productFile(product) { open(slot) } else { inspect() }
                    } label: {
                        HStack {
                            Label(BrowserContent.displayName(product.name),
                                  systemImage: product.kind == .executable ? "play.fill" : "square.stack.3d.up")
                                .foregroundColor(selected && folder.product == product.name ? .accentColor : .primary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("product-" + product.id)
                    .help("Select \(product.name) and open its source")
                    .disabled(folder.writingContent)
                }
            }
        } else {
            BrowserBranch(folder: folder, items: folder.items, selected: selected, folders: $folders, open: open, inspect: inspect)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

private extension View {
    func branchIdentifier(_ key: String, open: Bool) -> some View {
        accessibilityIdentifier((open ? "branch-open-" : "branch-closed-") + key)
    }
}

private struct BrowserBranch: View {
    let folder: BrowserFolder
    let items: [BrowserFolder.Item]
    let selected: Bool
    @Binding var folders: Set<String>
    let open: (Int) -> Void
    let inspect: () -> Void

    private func expansion(_ key: String) -> Binding<Bool> {
        Binding(get: { folders.contains(key) }, set: {
            if $0 { folders.insert(key) } else { folders.remove(key) }
        })
    }

    var body: some View {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: expansion(item.id)) {
                    BrowserBranch(folder: folder, items: children, selected: selected, folders: $folders, open: open, inspect: inspect)
                } label: {
                    Label(item.name, systemImage: "folder").lineLimit(1)
                        .branchIdentifier(item.id, open: folders.contains(item.id))
                }
            } else if let slot = item.slot {
                if item.id == "Package.swift", let dependencies = folder.package?.dependencies, !dependencies.isEmpty {
                    DisclosureGroup(isExpanded: expansion(item.id)) {
                        ForEach(dependencies.sorted { $0.id < $1.id }) { dependency in
                            let key = "package:" + dependency.id
                            DisclosureGroup(isExpanded: expansion(key)) {
                                VStack(alignment: .leading) {
                                    Text(dependency.requirement).font(.footnote)
                                        .accessibilityIdentifier("requirement-" + dependency.id)
                                    ForEach(dependency.products.sorted(), id: \.self) { name in
                                        Label(name, systemImage: "square.stack.3d.up")
                                            .accessibilityIdentifier("dependency-" + dependency.id + "-" + name)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            } label: {
                                Label(dependency.identity, systemImage: "shippingbox")
                                    .branchIdentifier(key, open: folders.contains(key))
                            }
                            .foregroundColor(.secondary)
                        }
                    } label: {
                        file(item, slot)
                            .branchIdentifier(item.id, open: folders.contains(item.id))
                    }
                } else {
                    file(item, slot)
                        .padding(.leading, 20)
                }
            }
        }
    }

    private func file(_ item: BrowserFolder.Item, _ slot: Int) -> some View {
        Button { open(slot) } label: {
            HStack {
                Label(item.name, systemImage: BrowserSelection.isResource(item.id) ? "lock.fill" :
                      item.name == "Package.swift" ? "shippingbox" : "doc")
                    .foregroundColor(selected && folder.selected == slot ? .accentColor : .primary)
                    .lineLimit(1)
                Spacer()
            }
        }
        .help(item.id)
        .accessibilityIdentifier("swift-file-" + item.id)
        .id(folder.rowID(slot))
        .contextMenu {
            ForEach(folder.content?.entries(in: item.id) ?? []) { site in
                Button("\(site.editor) · \(site.name)") {
                    Task { @MainActor in
                        await folder.inspect(site)
                        inspect()
                    }
                }
            }
            if folder.content?.configuration.allowsSource == true, !BrowserSelection.isResource(item.id) {
                Button("Swift Source") { open(slot) }
            }
        }
    }
}

struct BrowserQuickOpen: View {
    let folder: BrowserFolder
    let close: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let matches = folder.quickOpen.matches(query)
        VStack(alignment: .leading) {
            HStack {
                TextField("Find a file", text: $query)
                    .focused($focused)
                    .onSubmit {
                        // Return can arrive before the list renders the last keystroke.
                        if let first = folder.quickOpen.matches(query).first { open(first) }
                    }
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            }
            if matches.isEmpty { Text("No matching files").foregroundColor(.secondary) }
            List {
                ForEach(matches, id: \.self) { path in
                    Button { open(path) } label: {
                        Text(path).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .padding()
        .onAppear { focused = true }
    }

    private func open(_ path: String) {
        guard let slot = folder.paths.firstIndex(of: path) else { return }
        close()
        Task { @MainActor in
            if await folder.select(slot) { folder.reveal = .init() }
        }
    }
}
#endif
