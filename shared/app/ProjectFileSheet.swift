#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI
#if os(macOS) && canImport(ShakerProjectLibrary)
import ShakerProjectLibrary

/// The running app owns focus while playing. Keep View commands available
/// for the whole editor window, and out of Settings and other windows.
struct ProjectPaneActions {
    let sourceVisible, inspectorVisible: Bool
    let toggleSource, toggleInspector: @MainActor () -> Void
}

private struct ProjectPaneKey: FocusedValueKey { typealias Value = ProjectPaneActions }

extension FocusedValues {
    var projectPanes: ProjectPaneActions? {
        get { self[ProjectPaneKey.self] }
        set { self[ProjectPaneKey.self] = newValue }
    }
}

@MainActor struct EmbeddedProject {
    let shelf: MacShelf
    let tag: String
    let sidebar: (MacPackageOutline?) -> AnyView
    let close: () -> Void
}
#endif
#if os(iOS) || os(macOS)
import UniformTypeIdentifiers
#endif

/// Only the editor owns access to the checkout. A run gets the text and
/// its own storage identity, never the selected path or a Git credential.
struct ProjectFileSheet: View {
    let store: WebProjectStore
    var initialFolder: URL? = nil
    var savedProjectID: String? = nil
    @State private var openedInitialFolder = false
    let select: (String) -> Void
    #if os(macOS) && canImport(ShakerProjectLibrary)
    var embedded: EmbeddedProject? = nil
    @State private var editorOwner = UUID()
    @State private var sourceVisible = true
    @State private var initiallyRevealed: String?
    @State private var filterProduct = false
    @State private var indexedItems: [ProjectTreeItem] = []
    @State private var askingToLeave = false
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectFile?
    @State private var package: SwiftPackageFolder?
    @State private var selectedPath = ""
    #if os(macOS) && canImport(ShakerMCP)
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var inspecting = false
    #endif
    @State private var editID = UUID()
    @State private var filter = ""
    @State private var product = ""
    @State private var productFiles: [String]?
    @State private var indexing = false
    @State private var scan: Task<SwiftPackageFolder?, Error>?
    @State private var path = ""
    @State private var scoped: URL?
    #if os(iOS) || os(macOS)
    private enum PickerPurpose {
        case openExisting, createInFolder

        var contentTypes: [UTType] {
            switch self {
            case .openExisting: [.swiftSource, .folder]
            case .createInFolder: [.folder]
            }
        }
    }
    @State private var pickerPurpose: PickerPurpose = .openExisting
    @State private var picking = false
    #endif
    @State private var appName = ""
    @State private var repository: String?
    @State private var draft = SourceDraft()
    private var text: String { draft.text }
    #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
    @State private var agent = LiveEditorAgent()
    #endif
    @State private var status = ""
    @State private var conflict = false
    @State private var saveError: String?
    @State private var copyError: String?
    @State private var discard = false
    @State private var diagnostics: String?
    @State private var compiling = false
    @State private var running = false
    #if canImport(ShakerSourceLinks)
    @State private var showingLink = false
    #endif
    @State private var runID = UUID().uuidString

    private func fileLabel(_ file: ProjectFile) -> String {
        if package != nil { return selectedPath }
        if let savedProjectID, runID == savedProjectID,
           let entry = store.projects.first(where: { $0.id == savedProjectID }) {
            return entry.name + " / " + file.file.lastPathComponent
        }
        return file.file.path
    }

    private var dirty: Bool {
        guard let project else { return false }
        return !text.utf8.elementsEqual(project.original)
    }

    private var unsavedCount: Int {
        (package?.unsavedCount ?? 0) + (dirty ? 1 : 0)
    }

    private var discardTitle: String {
        unsavedCount > 1 ? "Discard edits to \(unsavedCount) files?" : "Discard your edits?"
    }

    @ViewBuilder private func editor(_ file: ProjectFile) -> some View {
        if !status.isEmpty { Text(status).font(.footnote) }
        if let saveError, dirty && !conflict { Text(saveError).font(.footnote) }
        if dirty && (conflict || saveError != nil) {
            Button("Keep My Edits as a Local Project") { keepCopy() }
            if let copyError { Text(copyError).font(.footnote) }
        }
        #if !os(macOS)
        connection(file)
        #endif
        CodeEditorView(text: Binding(get: { text }, set: { draft.type($0) }),
                       fileName: file.file.lastPathComponent)
            .id(file.file.path)
            .disabled(compiling)
        HStack {
            if compiling {
                ProgressView()
                Text("Building…")
            } else {
                Text(dirty ? "Unsaved edits" : "Saved")
                    .font(.footnote)
                Spacer()
                #if canImport(ShakerSourceLinks)
                if file.isPlayerSource && SourceLinkSheet.player != nil {
                    Button(package == nil ? "Share" : "Share File") { showingLink = true }
                        .disabled(dirty || conflict)
                        .accessibilityIdentifier("share-project-file")
                }
                #endif
                if package == nil && file.isPlayerSource {
                    Button("Run") { run() }
                        .accessibilityIdentifier("run-project-file")
                }
                Button("Save") { save() }
                    .disabled(!dirty || conflict)
                    .accessibilityIdentifier("save-project-file")
                    #if os(macOS)
                    .keyboardShortcut("s", modifiers: .command)
                    #endif
            }
        }
    }

    @ViewBuilder private func connection(_ file: ProjectFile) -> some View {
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        EditorAgentControls(agent: agent, draft: $draft, file: file.file,
                            available: file.isSwift && !compiling && !conflict && !text.utf8.contains(0),
                            isSource: file.isPlayerSource)
        #endif
    }

    #if os(macOS) && canImport(ShakerMCP)
    #if canImport(ShakerProjectLibrary)
    private func leaveEditor(_ action: () -> Void) {
        if canNavigate(nil) { action() }
    }

    private func canNavigate(_ deleting: WebProject?) -> Bool {
        !compiling && !running && confirmLeaving(deleting)
    }

    private func confirmLeaving(_ deleting: WebProject?) -> Bool {
        guard !askingToLeave else { return false }
        guard unsavedCount > 0 || deleting != nil else { return true }
        askingToLeave = true
        defer { askingToLeave = false }
        let changes = EditorChanges(file: project, draft: draft, package: package)
        let answer = EditorPrompt.ask(changes.names, deleting: deleting)
        guard answer != .cancel, embedded?.shelf.editorID == editorOwner else { return false }
        do {
            // A save can succeed for one file and fail for the next.
            // Only advance the active file's baseline if it was saved.
            let original = project?.original
            defer {
                if project?.original != original {
                    draft.endTyping()
                    editID = UUID()
                    status = ""
                    saveError = nil
                    copyError = nil
                    conflict = false
                }
            }
            return try changes.resolve(answer, file: &project, draft: draft, package: &package)
        } catch {
            if case EditorChanges.Failure.cannotSave(let name, _) = error,
               name == (package == nil ? project?.file.lastPathComponent : selectedPath) {
                saveError = String(describing: error)
            }
            EditorPrompt.failed(error)
            return false
        }
    }

    /// An idle package keeps its full on-disk outline. Drafts and the
    /// current product filter only affect the visible editor.
    private struct OutlineInput: Equatable, Sendable {
        let paths: [String]
        let product: [String]?
        let missing: Set<String>
        let inventory: PackageInventory?
    }

    private var outlineInput: OutlineInput? {
        guard let package else { return nil }
        return OutlineInput(paths: package.paths, product: filterProduct ? productFiles : nil,
                            missing: package.missingDrafts, inventory: package.inventory)
    }

    private func outline(_ folder: SwiftPackageFolder) -> MacPackageOutline {
        MacPackageOutline(folder: folder, items: indexedItems,
                          selected: sourceVisible && project != nil ? selectedPath : nil,
                          revealed: initiallyRevealed, dirtyFile: dirty ? selectedPath : nil,
                          choose: { name in
            sourceVisible = true
            choose(name)
        }, refresh: {
            guard !indexing, !compiling else { return }
            if project != nil { returnToFiles() }
            if project == nil { open(folder.root) }
        })
    }

    @ViewBuilder private var sourceColumn: some View {
        if let file = project {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: fileLabel(file))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                editor(file)
            }.padding(10)
        } else if indexing {
            ProgressView("Opening package…")
        } else if !status.isEmpty {
            ContentUnavailableView("Couldn’t Open", systemImage: "folder.badge.questionmark",
                                   description: Text(status))
        } else {
            ContentUnavailableView("Select a Swift file", systemImage: "doc.text")
        }
    }

    // NavigationSplitView owns the standard sidebar button. The two
    // optional panes can be hidden without replacing the running preview.
    private func editorLayout(_ host: EmbeddedProject) -> some View {
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $columns) {
                host.sidebar(package.map(outline))
            } detail: {
                GeometryReader { space in
                    let width = inspecting ? min(252, max(208, space.size.width * 0.26)) : 0
                    HStack(spacing: 0) {
                        HSplitView {
                            if sourceVisible {
                                sourceColumn
                                    .frame(minWidth: 224, idealWidth: 372, maxWidth: .infinity,
                                           maxHeight: .infinity)
                            }
                            desktopPreview
                                .frame(minWidth: 300, idealWidth: 670, maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(width: max(1, space.size.width - width - (inspecting ? 1 : 0)))
                        if inspecting {
                            Divider()
                            EditorInspector(agent: agent)
                                .frame(width: width)
                                .background(.bar)
                        }
                    }
                    .frame(height: space.size.height)
                }
                .navigationSplitViewColumnWidth(min: inspecting && sourceVisible ? 760 : 540, ideal: 940)
            }
            .navigationSplitViewStyle(.balanced)
            if let file = project {
                Divider()
                connection(file).id(file.file)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.bar)
            }
        }
    }

    @ViewBuilder private func inWindow(_ host: EmbeddedProject) -> some View {
        editorLayout(host)
            .focusedSceneValue(\.projectPanes, ProjectPaneActions(
                sourceVisible: sourceVisible, inspectorVisible: inspecting,
                toggleSource: { sourceVisible.toggle() }, toggleInspector: { inspecting.toggle() }))
            .navigationTitle(package?.summary?.name ?? initialFolder?.lastPathComponent ??
                             store.projects.first { $0.id == savedProjectID }?.name ?? "Shaker")
            .toolbar {
                if let folder = package, let summary = folder.summary {
                    ToolbarItem(placement: .principal) {
                        productPicker(summary, folder: folder).labelsHidden()
                            .help("Choose a package product")
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Toggle(isOn: $filterProduct) {
                            Label("Only Show Product Files", systemImage: "line.3.horizontal.decrease.circle")
                        }
                        .toggleStyle(.button)
                        .labelStyle(.iconOnly)
                        .help(filterProduct ? "Show all package files" : "Only show files in this product")
                        .disabled(product.isEmpty)
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if project == nil { MCPSettingsButton() }
                    Button {
                        sourceVisible.toggle()
                    } label: {
                        Label(sourceVisible ? "Hide Source" : "Show Source", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .accessibilityIdentifier("toggle-source")
                    .help(sourceVisible ? "Hide Source" : "Show Source")
                    Button {
                        inspecting.toggle()
                    } label: { Label(inspecting ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right") }
                    .accessibilityIdentifier("show-inspector")
                    .help(inspecting ? "Hide Inspector" : "Show Inspector")
                    Button {
                        leaveEditor(host.close)
                    } label: { Label(savedProjectID == nil ? "Close Project" : "Back to Project", systemImage: "xmark") }
                    .disabled(compiling)
                    .help(savedProjectID == nil ? "Close this project" : "Back to project history")
                }
            }
            .background { EditorWindowClose { confirmLeaving(nil) }.frame(width: 0, height: 0) }
            .task(id: outlineInput) {
                guard let input = outlineInput else { return }
                let (all, visible) = await Task.detached(priority: .userInitiated) {
                    let all = ProjectTreeItem.tree(paths: input.paths, inventory: input.inventory)
                    if input.product == nil && input.missing.isEmpty { return (all, all) }
                    let paths = input.missing.sorted() + (input.product ?? input.paths)
                    return (all, ProjectTreeItem.tree(paths: paths, inventory: input.product == nil ? input.inventory : nil))
                }.value
                guard !Task.isCancelled, input == outlineInput, host.shelf.editorID == editorOwner else { return }
                indexedItems = visible
                host.shelf.cache(all, omission: input.inventory?.omission, for: host.tag)
            }
            .onAppear {
                host.shelf.editorID = editorOwner
                host.shelf.beforeLeaving = canNavigate
            }
            .onDisappear {
                if host.shelf.editorID == editorOwner {
                    host.shelf.beforeLeaving = nil
                    host.shelf.editorID = nil
                }
            }
            .onChange(of: package == nil && project?.isPlayerSource == true,
                      initial: true) { _, ready in
                ShakerActions.shared.projectOpen = ready
            }
            .onChange(of: [product, selectedPath]) { _, _ in
                if let package, project != nil, host.shelf.editorID == editorOwner {
                    host.shelf.remember(tag: host.tag, product: product, source: selectedPath, in: package)
                }
            }
            .onChange(of: ShakerActions.shared.runRequests) { _, _ in
                if package == nil { run() }
            }
    }
    #endif

    private var desktopEditor: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Close") {
                    if unsavedCount > 0 { discard = true } else { disconnectAgent(); dismiss() }
                }
                .disabled(compiling)
                .confirmationDialog(discardTitle, isPresented: $discard, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) { disconnectAgent(); dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                }
                Spacer()
                Text(verbatim: package?.summary?.name ?? package?.root.lastPathComponent ?? project?.file.lastPathComponent ?? "")
                    .font(.headline).lineLimit(1)
                Spacer()
                Button {
                    columns = columns == .detailOnly ? .all : .detailOnly
                } label: { Label("Toggle Source", systemImage: "chevron.left.forwardslash.chevron.right") }
                    .help("Toggle Source")
                Button { inspecting.toggle() } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }.help("Inspector")
            }
            .labelStyle(.iconOnly)
            .padding(10)
            Divider()
            if let file = project {
                VStack(alignment: .leading, spacing: 6) {
                    connection(file).id(file.file)
                }
                .padding(10)
                Divider()
            }
            // A sheet with an embedded split view cannot grow a fourth
            // AppKit split column reliably. Reserve inspector space here.
            HStack(spacing: 0) {
                desktopColumns
                if inspecting {
                    Divider()
                    EditorInspector(agent: agent).frame(width: 218)
                }
            }
        }
    }

    private var desktopColumns: some View {
        NavigationSplitView(columnVisibility: $columns) {
            desktopSources
        } content: {
            if let file = project {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: fileLabel(file))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    editor(file)
                }
                .padding(10)
                .navigationSplitViewColumnWidth(min: 300, ideal: 460)
            } else if indexing {
                ProgressView("Opening package…")
            } else if !status.isEmpty {
                ContentUnavailableView("Couldn’t Open", systemImage: "folder.badge.questionmark",
                                       description: Text(status))
            } else {
                ContentUnavailableView("Select a Swift file", systemImage: "doc.text")
            }
        } detail: {
            desktopPreview
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder private var desktopSources: some View {
        if let folder = package {
            desktopFiles(folder)
        } else if let file = project {
            List { Label(file.file.lastPathComponent, systemImage: "swift") }
        }
    }

    private var desktopPreview: some View {
        EditorPreview(agent: agent, revision: draft.revision)
            .frame(minWidth: 210, maxWidth: .infinity, maxHeight: .infinity)
            .padding()
    }

    private func desktopFiles(_ folder: SwiftPackageFolder) -> some View {
        let missing = folder.missingDrafts
        let paths = (missing.sorted() + (productFiles ?? folder.paths)).filter {
            filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)
        }
        return VStack(alignment: .leading) {
            if let summary = folder.summary {
                productPicker(summary, folder: folder).labelsHidden()
            } else {
                Text(SwiftPackageFolder.unsupportedManifest).font(.caption)
            }
            HStack {
                TextField("Filter Swift files", text: $filter)
                Button {
                    if project != nil { returnToFiles() }
                    if project == nil { open(folder.root) }
                } label: { Label("Refresh Files", systemImage: "arrow.clockwise") }
                    .labelStyle(.iconOnly).disabled(indexing || compiling)
                    .help("Refresh the package’s file list")
            }
            if let repository { Label("Git · " + repository, systemImage: "folder").font(.caption) }
            if project == nil && !status.isEmpty { Text(status).font(.footnote) }
            if indexing { ProgressView() }
            List(selection: Binding<String?>(get: { project == nil ? nil : selectedPath }, set: { path in
                if let path { choose(path) }
            })) {
                ForEach(paths, id: \.self) { name in
                    let components = name.split(separator: "/")
                    HStack {
                        VStack(alignment: .leading) {
                            Text(verbatim: String(components.last ?? "")).lineLimit(1)
                            if components.count > 1 {
                                Text(verbatim: components.dropLast().joined(separator: "/"))
                                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).font(.caption)
                            }
                        }
                        Spacer()
                        if missing.contains(name) {
                            Image(systemName: "exclamationmark.triangle").accessibilityLabel("Missing")
                        } else if folder.hasDraft(name) || (selectedPath == name && dirty) {
                            Image(systemName: "circle.fill").font(.caption2).accessibilityLabel("Unsaved")
                        }
                    }
                    .tag(name)
                    .help(name)
                }
            }.listStyle(.sidebar)
        }
        .padding(8)
        .navigationSplitViewColumnWidth(min: 170, ideal: 215, max: 340)
    }
    #endif

    private func productPicker(_ summary: PackageSummary, folder: SwiftPackageFolder) -> some View {
        Picker("Product", selection: Binding(get: { product }, set: { showProduct($0, in: folder) })) {
            Text("All files").tag("")
            ForEach(summary.executables, id: \.self) { name in
                Text(verbatim: name).tag(name)
            }
            ForEach(summary.libraries.keys.sorted(), id: \.self) { name in
                Text(verbatim: name + " (library)").tag(name)
            }
        }
        .accessibilityIdentifier("package-product")
    }

    private var compactEditor: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if let file = project {
                    if let repository {
                        Label("Git · " + repository, systemImage: "folder")
                            .font(.caption)
                    }
                    if package != nil {
                        HStack {
                            Button("Files") { returnToFiles() }.disabled(compiling)
                            Text(verbatim: selectedPath).font(.caption).lineLimit(2)
                        }
                    } else {
                        Text(verbatim: fileLabel(file)).font(.caption).lineLimit(2)
                    }
                    editor(file)
                } else if indexing {
                    ProgressView()
                    Text("Reading package files…")
                    Spacer()
                } else if let package {
                    packageBrowser(package)
                } else {
                    picker
                    if !status.isEmpty { Text(status) }
                    Spacer()
                }
            }
            .padding()
            .navigationTitle(project?.file.lastPathComponent ?? package?.root.lastPathComponent ?? "Open Swift Project")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if unsavedCount > 0 { discard = true } else { disconnectAgent(); dismiss() }
                    }.disabled(compiling)
                }
            }
            .confirmationDialog(discardTitle, isPresented: $discard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { disconnectAgent(); dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS) && canImport(ShakerProjectLibrary)
        if let embedded {
            inWindow(embedded)
        } else if package != nil || project != nil {
            desktopEditor
        } else {
            compactEditor
        }
        #elseif os(macOS) && canImport(ShakerMCP)
        if package != nil || project != nil {
            desktopEditor
        } else {
            compactEditor
        }
        #else
        compactEditor
        #endif
    }

    var body: some View {
        content
        #if os(macOS) && canImport(ShakerMCP)
        .frame(minWidth: 962, idealWidth: 1240, minHeight: 580, idealHeight: 780)
        #else
        .windowSheetFrame(minWidth: 720, minHeight: 560)
        #endif
        .interactiveDismissDisabled(unsavedCount > 0 || compiling)
        .sheet(isPresented: Binding(get: { diagnostics != nil }, set: { if !$0 { diagnostics = nil } })) {
            BuildDiagnosticsSheet(diagnostics: diagnostics ?? "")
        }
        #if canImport(ShakerSourceLinks)
        .sheet(isPresented: $showingLink) {
            if let file = project, file.isPlayerSource {
                SourceLinkSheet(projectName: package?.summary?.name ?? file.file.deletingPathExtension().lastPathComponent,
                                fileName: package == nil ? file.file.lastPathComponent : selectedPath) {
                    file.savedPlayerSource(matching: text)
                }
            }
        }
        #endif
        .runCover(isPresented: $running)
        .task {
            if let savedProjectID, !openedInitialFolder {
                openedInitialFolder = true
                do {
                    let file = try ProjectCopies.savedFile(id: savedProjectID, in: ShakerFiles.root)
                    edit(file, savedID: savedProjectID)
                } catch {
                    status = "Couldn’t open this project’s App.swift. " + String(describing: error)
                }
            } else if let initialFolder, !openedInitialFolder {
                openedInitialFolder = true
                #if os(macOS) && canImport(ShakerProjectLibrary)
                open(initialFolder, created: embedded?.shelf.created == true && embedded?.shelf.external == initialFolder)
                #else
                open(initialFolder)
                #endif
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if !compiling && !running { await refresh() }
            }
        }
        #if os(iOS) || os(macOS)
        .fileImporter(isPresented: $picking, allowedContentTypes: pickerPurpose.contentTypes) { result in
            do {
                let url = try result.get()
                switch pickerPurpose {
                case .openExisting: open(url)
                case .createInFolder: createApp(in: url)
                }
            } catch { status = error.localizedDescription }
        }
        #endif
        .onDisappear {
            #if canImport(ShakerSourceLinks)
            if showingLink { return }
            #endif
            disconnectAgent()
            editID = UUID()
            scan?.cancel()
            if !running { releaseScope() }
        }
    }

    @ViewBuilder private var picker: some View {
        #if os(iOS) || os(macOS)
        Text("New Swift App").font(.headline)
        Text("Start with a working counter. Shaker creates a Swift package in a new folder with the name you choose.")
        HStack {
            TextField("App name", text: $appName)
                .accessibilityIdentifier("new-package-name")
            Button("Choose Location…") {
                pickerPurpose = .createInFolder
                picking = true
            }
                .disabled(appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("new-package-location")
        }
        Divider()
        Text("Open Existing").font(.headline)
        #endif
        Text("Open a Swift file, a Main.swift folder or a Swift package. Saving writes directly to the selected file.")
        #if os(iOS) || os(macOS)
        Button("Choose File or Folder…") {
            pickerPurpose = .openExisting
            picking = true
        }
        #else
        TextField("Full path to a Swift file or folder", text: $path).plainTextEntry()
        Button("Open") { open(URL(fileURLWithPath: path)) }.disabled(!path.hasPrefix("/"))
        #endif
    }

    #if os(iOS) || os(macOS)
    private func createApp(in parent: URL) {
        guard !indexing, package == nil, project == nil else { return }
        if parent.startAccessingSecurityScopedResource() { scoped = parent }
        do {
            let folder = try StarterApp.create(named: appName, in: parent,
                                               counter: TemplateSources.byName["Counter.swift"] ?? "")
            open(folder, created: true)
        } catch {
            releaseScope()
            status = String(describing: error)
        }
    }
    #endif

    private func releaseScope() {
        #if os(iOS) || os(macOS)
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        #endif
    }

    private func open(_ url: URL, created: Bool = false) {
        guard !indexing else { return }
        let existing = package
        #if os(iOS) || os(macOS)
        if !created, existing == nil, url.startAccessingSecurityScopedResource() { scoped = url }
        #endif
        indexing = true
        #if os(macOS) && canImport(ShakerProjectLibrary)
        let library = embedded?.shelf.library
        let record = embedded?.shelf.external == url ? embedded?.shelf.current : nil
        let chosen = embedded?.shelf.chosenDirectory
        #endif
        let task = Task.detached(priority: .userInitiated) { () throws -> SwiftPackageFolder? in
            if let existing { return try existing.refreshed() }
            #if os(macOS) && canImport(ShakerProjectLibrary)
            if let library, let record {
                if record.directoryIdentity == nil, let chosen,
                   chosen.url.path.utf8.elementsEqual(record.path.utf8) {
                    try chosen.check()
                    return try SwiftPackageFolder(opening: chosen, includingResources: true)
                }
                return try library.reopen(record, granted: url, includingResources: true)
            }
            return try SwiftPackageFolder(opening: url, includingResources: true)
            #else
            return try SwiftPackageFolder(opening: url)
            #endif
        }
        scan = task
        Task { @MainActor in
            defer {
                indexing = false
                scan = nil
            }
            do {
                let folder = try await task.value
                guard !task.isCancelled else { return }
                if let scanned = folder {
                    let folder = try package?.adoptingIndex(of: scanned) ?? scanned
                    package = folder
                    showProduct(product, in: folder)
                    repository = folder.repository?.lastPathComponent
                    status = ""
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing == nil && !created {
                        indexing = false
                        if let choice = record?.product { showProduct(choice, in: folder) }
                        if let source = record?.source, folder.paths.contains(where: { $0.utf8.elementsEqual(source.utf8) }) {
                            choose(source)
                        } else if folder.paths.contains("Package.swift") {
                            choose("Package.swift")
                        }
                    }
                    if existing == nil, let host = embedded, let request = host.shelf.destination,
                       request.tag == host.tag {
                        host.shelf.destination = nil
                        indexing = false
                        choose(request.path)
                    }
                    #endif
                    if created {
                        do {
                            let entry = try folder.open(StarterApp.entry)
                            selectedPath = StarterApp.entry
                            edit(entry)
                            #if canImport(ShakerMCP) && os(macOS)
                            agent.run(file: entry.file, draft: $draft)
                            #endif
                        } catch { status = String(describing: error) }
                    }
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing == nil, project != nil { initiallyRevealed = selectedPath }
                    #endif
                    return
                }
                let file = try ProjectFile(opening: url)
                guard file.isSwift else {
                    status = "Select the Swift source file. Open .shaker documents in 3D Studio."
                    releaseScope()
                    return
                }
                repository = file.repository?.lastPathComponent
                edit(file)
            } catch {
                if existing == nil {
                    releaseScope()
                    status = String(describing: error)
                } else {
                    status = "Couldn’t refresh. The previous file list and edits are still here. " + String(describing: error)
                }
            }
        }
    }

    private func showProduct(_ name: String, in folder: SwiftPackageFolder) {
        let paths = folder.paths(forProduct: name)
        product = paths == nil ? "" : name
        productFiles = paths
    }

    private func packageBrowser(_ folder: SwiftPackageFolder) -> some View {
        let missing = folder.missingDrafts
        let matches = (missing.sorted() + (productFiles ?? folder.paths)).filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 8) {
            if let repository { Label("Git · " + repository, systemImage: "folder").font(.caption) }
            if let summary = folder.summary {
                HStack {
                    Text(verbatim: summary.name).font(.headline)
                    Spacer()
                    if !summary.executables.isEmpty || !summary.libraries.isEmpty {
                        productPicker(summary, folder: folder)
                    }
                }
            } else {
                Text(SwiftPackageFolder.unsupportedManifest).font(.footnote)
            }
            Text("Browse and edit package sources. Shaker won’t run the manifest or fetch dependencies.")
                .font(.footnote)
            if folder.unsavedCount > 0 {
                Text(folder.unsavedCount == 1 ? "1 unsaved file" : "\(folder.unsavedCount) unsaved files").font(.footnote)
            }
            HStack {
                TextField("Filter Swift files", text: $filter).plainTextEntry()
                Button("Refresh Files") { open(folder.root) }
                    .accessibilityIdentifier("refresh-package-files")
            }
            if !status.isEmpty { Text(status).font(.footnote) }
            if matches.isEmpty { Text("No matching Swift files.") }
            List {
                ForEach(matches, id: \.self) { name in
                    Button {
                        choose(name)
                    } label: {
                        HStack {
                            Text(verbatim: name).font(.system(size: 13, design: .monospaced))
                            Spacer()
                            if missing.contains(name) {
                                Text("Missing · Unsaved").font(.caption)
                            } else if folder.hasDraft(name) { Text("Unsaved").font(.caption) }
                        }
                    }
                }
            }
        }
    }

    private func choose(_ name: String) {
        guard !indexing, !compiling, var folder = package,
              project == nil || name != selectedPath else { return }
        do {
            // Only move ownership after both operations succeed. A missing or
            // replaced target must leave the visible draft and its agent intact.
            if var previous = project {
                previous.draft = Data(text.utf8)
                try folder.storeDraft(previous, at: selectedPath)
            }
            let missing = folder.missingDrafts.contains(name)
            let file = try folder.beginEditing(name)
            package = folder
            selectedPath = name
            edit(file)
            if missing {
                conflict = true
                status = "This file is no longer in the package. Keep a local copy to recover your edits."
            }
        } catch { status = String(describing: error) }
    }

    private func disconnectAgent() {
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        agent.stop()
        #endif
    }

    private func edit(_ file: ProjectFile, savedID: String? = nil) {
        disconnectAgent()
        editID = UUID()
        // Run and Edit Source → Run refer to one saved app. An unrelated
        // file opened through the picker never inherits its storage.
        runID = savedID ?? UUID().uuidString
        project = file
        draft = SourceDraft(String(decoding: file.draft, as: UTF8.self))
        status = ""
        conflict = false
        saveError = nil
        copyError = nil
    }

    private func returnToFiles() {
        guard !compiling, var file = project, package != nil else { return }
        file.draft = Data(text.utf8)
        do { try package?.storeDraft(file, at: selectedPath) }
        catch {
            status = String(describing: error)
            return
        }
        clearEditor()
    }

    private func clearEditor() {
        disconnectAgent()
        editID = UUID()
        project = nil
        draft = SourceDraft()
        status = ""
    }

    private func refresh() async {
        guard let opened = project else { return }
        let request = editID
        // The checkout may live on a slow volume. Read outside the UI
        // thread, then compare to the latest draft, including keystrokes
        // that arrived during the read. Ignore results overtaken by Save.
        let read = await Task.detached(priority: .utility) {
            Result {
                var latest = opened
                // The active text binding owns the current draft. The copy in
                // opened may predate an undo or another edit in this view.
                latest.draft = opened.original
                try latest.refresh()
                return latest
            }
        }.value
        guard !Task.isCancelled, request == editID, project?.original == opened.original else { return }
        do {
            let file = try read.get()
            if file.original != opened.original {
                guard !dirty || text.utf8.elementsEqual(file.original) else { throw ProjectError.conflict }
                project = file
                disconnectAgent()
                draft = SourceDraft(String(decoding: file.original, as: UTF8.self))
                if selectedPath == "Package.swift", let folder = package { open(folder.root) }
                status = "Updated from disk."
                saveError = nil
                copyError = nil
            } else if conflict { status = "" }
            conflict = false
        } catch {
            disconnectAgent()
            conflict = true
            status = "Your text is still here. " + String(describing: error)
        }
    }

    private func save() {
        guard var file = project, dirty else { return }
        file.draft = Data(text.utf8)
        do {
            try file.save()
            draft.endTyping()
            editID = UUID()
            project = file
            status = ""
            saveError = nil
            copyError = nil
            conflict = false
            if selectedPath == "Package.swift", let folder = package { open(folder.root) }
        } catch ProjectError.conflict {
            disconnectAgent()
            conflict = true
            status = ProjectError.conflict.description
        } catch ProjectError.busy {
            saveError = ProjectError.busy.description
        } catch {
            // A clean disk refresh must not hide a failed write. Keep the
            // local copy action available and allow an explicit retry.
            #if os(iOS) || os(macOS)
            let reason = (error as? ProjectError)?.description ?? error.localizedDescription
            saveError = reason + " If you selected just the file, keep a local copy of your edits, then open the containing folder instead."
            #else
            saveError = String(describing: error)
            #endif
        }
    }

    private func keepCopy() {
        guard let project else { return }
        let title = project.file.deletingPathExtension().lastPathComponent + " (local edits)"
        do {
            // Recovering one package file keeps the user in the package browser.
            // Keep the library selection consistent across a relaunch too.
            let local = try store.saveCopy(named: title, source: Data(text.utf8), select: package == nil)
            if package != nil {
                clearEditor()
                status = "Saved a separate local project named " + local.name + "."
                return
            }
            select(local.id)
            #if os(macOS) && canImport(ShakerProjectLibrary)
            if embedded != nil { return }
            #endif
        } catch {
            copyError = "Couldn’t save the local project. Your edits are still here. Check storage and try again."
            return
        }
        dismiss()
    }

    private func run() {
        guard package == nil, project?.isPlayerSource == true, !compiling else { return }
        compiling = true
        let source = text
        let request = editID
        Task { @MainActor in
            defer { compiling = false }
            do {
                _ = try await ProjectBuilds.shared.run(project: runID, source: source) {
                    request == editID && !conflict && text.utf8.elementsEqual(source.utf8)
                }
                if let present = ShakerSurfaces.presentRun { present() }
                else { running = true }
            } catch { diagnostics = String(describing: error) }
        }
    }
}
#endif
