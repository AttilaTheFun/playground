#if os(WASI)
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
    @State private var folders = Set<String>()

    var body: some View {
        ScrollViewReader { reader in
            DisclosureGroup(isExpanded: $expanded) {
                BrowserBranch(folder: folder, items: folder.items, selected: selected, folders: $folders) { slot in
                    Task { @MainActor in
                        // A paused draft blocks replacing the selected file,
                        // but the project must still open on that draft so
                        // its recovery controls remain reachable.
                        if await folder.select(slot) || folder.error != nil { show() }
                    }
                }
                if folder.items.isEmpty { Text(folder.error ?? "").font(.footnote) }
            } label: {
                Label(name, systemImage: "folder").lineLimit(1)
            }
            .contextMenu { Button("Delete Browser Copy", role: .destructive, action: delete) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", role: .destructive, action: delete)
            }
            .onAppear { if selected { reveal(reader) } }
            .onChange(of: selected) { value in if value { reveal(reader) } }
            .onChange(of: folder.selected) { _ in if selected { reveal(reader) } }
            .onChange(of: folder.reveal) { _ in
                guard selected else { return }
                reveal(reader)
                BrowserProjectHost.service?.revealFile(folder: folder.id, slot: Int32(folder.selected), compact: false)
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
                    BrowserBranch(folder: folder, items: folder.items, selected: true, folders: $folders) { slot in
                        close()
                        guard slot != folder.selected else { return }
                        Task { @MainActor in await folder.select(slot) }
                    }
                }
                .onAppear {
                    reader.scrollTo(folder.rowID(folder.selected))
                    BrowserProjectHost.service?.revealFile(folder: folder.id, slot: Int32(folder.selected), compact: true)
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

private struct BrowserBranch: View {
    let folder: BrowserFolder
    let items: [BrowserFolder.Item]
    let selected: Bool
    @Binding var folders: Set<String>
    let open: (Int) -> Void

    var body: some View {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: Binding(
                    get: { folders.contains(item.id) },
                    set: { if $0 { folders.insert(item.id) } else { folders.remove(item.id) } }
                )) {
                    BrowserBranch(folder: folder, items: children, selected: selected, folders: $folders, open: open)
                } label: {
                    Label(item.name, systemImage: "folder").lineLimit(1)
                }
            } else if let slot = item.slot {
                if item.id == "Package.swift", let dependencies = folder.package?.dependencies, !dependencies.isEmpty {
                    DisclosureGroup {
                        ForEach(dependencies) { dependency in
                            DisclosureGroup {
                                VStack(alignment: .leading) {
                                    Text(dependency.requirement).font(.footnote)
                                    ForEach(dependency.products, id: \.self) { name in
                                        Label(name, systemImage: "square.stack.3d.up")
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            } label: {
                                Label(dependency.identity, systemImage: "shippingbox")
                            }
                            .foregroundColor(.secondary)
                        }
                    } label: {
                        file(item, slot)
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
                Label(item.name, systemImage: item.name == "Package.swift" ? "shippingbox" : "doc")
                    .foregroundColor(selected && folder.selected == slot ? .accentColor : .primary)
                    .lineLimit(1)
                Spacer()
            }
        }
        .help(item.id)
        .accessibilityIdentifier("swift-file-" + item.id)
        .id(folder.rowID(slot))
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
