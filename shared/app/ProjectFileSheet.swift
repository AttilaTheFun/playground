#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI
#if canImport(ShakerEditor) && canImport(ShakerMedia)
import ShakerEditor
import ShakerEditorDescription
#endif
#if os(macOS) && canImport(ShakerProjectLibrary)
import AppKit
import ShakerProjectLibrary

/// The running app owns focus while playing. Keep View commands available
/// for the whole editor window, and out of Settings and other windows.
struct ProjectPaneActions {
    let previewVisible, canReveal, canSearch, canExport, canRun: Bool
    let undo, redo, reveal, quickOpen, export, togglePreview, run: @MainActor () -> Void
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
    let reveal: () -> Void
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
    #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
    var takeStartupRun: ((String) -> Bool)? = nil
    #endif
    #if os(macOS) && canImport(ShakerProjectLibrary)
    var embedded: EmbeddedProject? = nil
    @State private var editorOwner = UUID()
    @AppStorage("shaker.project.preview") private var previewVisible = true
    @State private var showingQuickOpen = false
    @State private var quickOpenChoice: String?
    @State private var sourceIndex: ProjectQuickOpen?
    @State private var showingExport = false
    @State private var pendingExport: (product: String, revision: String)?
    @State private var indexedItems: [ProjectTreeItem] = []
    @State private var askingToLeave = false
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectFile?
    @State private var package: SwiftPackageFolder?
    @State private var selectedPath = ""
    #if os(macOS) && canImport(ShakerMCP)
    @State private var navigatorRevision = UUID()
    #endif
    @State private var editID = UUID()
    @State private var saves = EditorAutosave(
        applicationSupport: ShakerFiles.root.deletingLastPathComponent().resolvingSymlinksInPath())
    @State private var reloadChoice = false
    @State private var diskChoice: ProjectFile?
    @State private var rescanManifest = false
    #if os(iOS) || os(macOS)
    @State private var webRun: URL?
    @State private var previewListing: ProjectCanvas.Listing?
    @State private var previewLaunch: ProjectCanvas.Launch?
    #endif
    #if os(iOS) || os(macOS)
    @Environment(\.scenePhase) private var phase
    #endif
    @State private var filter = ""
    @State private var product = ""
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
    @State private var projectHistory = ProjectHistory()
    @State private var contentScan = UUID()
    #if canImport(ShakerEditor) && canImport(ShakerMedia)
    @State private var creative = CreativeSession()
    @State private var loadedScan: UUID?
    @State private var navigatorMode: EditorConfiguration.Navigator?
    @State private var contentSource: String?
    @State private var addingMedia = false
    @State private var createdMedia: ProjectMediaCreation?
    @State private var openingMedia: (scan: UUID, path: String)?
    #if os(Linux) || os(Windows)
    @State private var fileNavigation = ProjectNavigator()
    #endif
    #endif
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
    #if os(Windows)
    private struct Terminal: Identifiable {
        let id = UUID()
        let title: String
        let command: CommandInterpreter
    }
    @State private var terminal: Terminal?
    #endif
    #if os(iOS) || os(Windows)
    @State private var builtLibrary: String?
    #endif
    #if os(iOS)
    @State private var application: ProjectInstance?
    @State private var mobilePreview = false
    @State private var mobileColumn = NavigationSplitViewColumn.sidebar
    @State private var mobileVisibility = NavigationSplitViewVisibility.all
    @State private var mobileItems: [ProjectTreeItem] = []
    @Environment(\.horizontalSizeClass) private var mobileSize
    #if canImport(ShakerProjectLibrary)
    var mobileShelf: MobileProjectShelf? = nil
    var openMobileProject: ((MobileProjectShelf.Destination) -> Void)? = nil
    @State private var mobileDeparture: (destination: MobileProjectShelf.Destination, edits: EditorChanges)?
    #endif
    #endif
    #if canImport(ShakerSourceLinks)
    // Present the choice and its editor together. A separately presented
    // sheet can otherwise build the first review for the previous choice.
    private enum LinkRequest: Hashable, Identifiable {
        case file

        var id: Self { self }
    }
    @State private var linkRequest: LinkRequest?

    @ViewBuilder private var fileLink: some View {
        if let file = project, file.isPlayerSource {
            SourceLinkSheet(projectName: package?.summary?.name ?? file.file.deletingPathExtension().lastPathComponent,
                            fileName: package == nil ? file.file.lastPathComponent : selectedPath) {
                file.savedPlayerSource(matching: text)
            }
        }
    }
    #endif
    @State private var runID = UUID().uuidString

    #if canImport(ShakerSourceLinks) && (os(iOS) || os(macOS))
    @ViewBuilder private var shareAction: some View {
        if project?.isPlayerSource == true {
            let source = Button {
                if flushEdits() { linkRequest = .file }
            } label: { Label("Share Swift Source", systemImage: "square.and.arrow.up") }
            source.help("Share Swift source").disabled(compiling)
        }
    }
    #endif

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
        if conflict || (dirty && saveError != nil) {
            VStack(alignment: .leading, spacing: 8) {
                Label(conflict ? (status.isEmpty ? "Autosave paused. Another edit is on disk." : status)
                               : (saveError ?? "Autosave paused."), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.primary)
                    .accessibilityIdentifier("autosave-problem")
                HStack {
                    if conflict {
                        Button("Review Disk Copy…") { reviewDiskCopy() }
                    } else {
                        Button("Retry Save") { flushEdits(retry: true) }
                    }
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    Button("Show Backup") { ShakerActions.shared.request(.revealRecovery) }
                    Button("Save a Copy…") { saveDraftCopy(file) }
                    #else
                    Button("Keep My Edits as a Local Project") { keepCopy() }
                    #endif
                }
                if let copyError { Text(copyError).font(.footnote) }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.17))
            .confirmationDialog("Which version should this file keep?", isPresented: $reloadChoice,
                                titleVisibility: .visible) {
                Button("Reload from Disk", role: .destructive) { reloadFromDisk() }
                Button("Save My Edits", role: .destructive) { replaceReviewedVersion() }
                Button("Keep Editing", role: .cancel) { diskChoice = nil }
            } message: {
                Text("Reload discards your edits. Save My Edits keeps a recovery copy of the other version first.")
            }
        } else if !status.isEmpty {
            Text(status).font(.footnote).padding(8)
        }
        #if !os(macOS)
        connection(file)
        #endif
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        if showingSource {
            if detail == .productSource {
                HStack(spacing: 10) {
                    Button { contentSource = nil } label: {
                        Label("Documents", systemImage: "chevron.backward").editorLabelStyle()
                    }
                    .accessibilityIdentifier("show-content-documents")
                    Text(verbatim: selectedPath).font(.caption).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
            }
            SwiftSourceEditor(editing: .init(
                get: { SourceBuffer(name: file.file.lastPathComponent, text: text) },
                set: { typeSource($0.text, for: file.file) }))
                .id(file.file.path)
                .disabled(compiling)
                #if os(iOS) || os(macOS)
                .environment(\.editorLaunches, launches + previewLaunches)
                #endif
        } else {
            CreativeWelcome(session: creative, open: openEditor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #else
        CodeEditorView(text: Binding(get: { text }, set: { typeSource($0, for: file.file) }),
                       fileName: file.file.lastPathComponent)
            .id(file.file.path)
            .disabled(compiling)
            #if os(iOS) || os(macOS)
            .environment(\.editorLaunches, previewLaunches)
            #endif
        #endif
        #if !os(macOS)
        if compiling { ProgressView("Building…") }
        #endif
    }

    private func typeSource(_ value: String, for file: URL) {
        guard project?.file == file else { return }
        var next = draft
        next.type(value)
        recordChange(next)
    }

    // Text, the visual editor and a connected agent enter through this one
    // boundary. Saves and loads do not create extra history entries.
    private func recordChange(_ next: SourceDraft) {
        guard next.revision != draft.revision else { return }
        if package != nil { projectHistory.record(next, at: selectedPath) }
        draft = next
    }

    private func canStep(_ redo: Bool) -> Bool {
        guard !compiling, !indexing, !conflict, !askingAboutEdits else { return false }
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        guard !creative.movingOriginal, !creative.savingAsset, !creative.mediaInput.committing else { return false }
        #endif
        if package != nil { return projectHistory.next(redo: redo) != nil }
        return redo ? draft.canRedo : draft.canUndo
    }

    private func history(_ redo: Bool) {
        guard canStep(redo) else { return }
        guard package != nil else {
            if redo { draft.redo() } else { draft.undo() }
            return
        }
        guard let action = projectHistory.next(redo: redo) else { return }
        if project == nil || selectedPath != action.path { choose(action.path) }
        guard project != nil, selectedPath == action.path, !conflict else {
            // Do not discard history on a failed save. A disappeared target,
            // however, cannot be offered again or block all earlier changes.
            if package?.paths.contains(action.path) == false {
                projectHistory.forget(action.path)
                status = "The file for that edit is no longer in the project."
            }
            return
        }
        var next = draft, proposed = projectHistory
        guard proposed.apply(action, at: selectedPath, to: &next) else {
            projectHistory = proposed
            status = "The file changed outside Shaker. Its previous edits are no longer available."
            return
        }
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        let revision = draft.revision
        if creative.restoreIfNeeded(before: next.text, in: selectedPath, completed: { error in
            if let error { status = error; return }
            guard selectedPath == action.path, draft.revision == revision,
                  projectHistory.next(redo: redo) == action else { return }
            history(redo)
        }) { return }
        #endif
        projectHistory = proposed
        draft = next
    }

    #if canImport(ShakerEditor) && canImport(ShakerMedia)
    #if os(iOS) || os(macOS)
    private var launches: [EditorLaunch] {
        guard let content = creative.content, content.includes(draft, at: selectedPath) else { return [] }
        let grouped = Dictionary(grouping: content.items(in: selectedPath)) { $0.line(in: selectedPath) ?? $0.line }
        return grouped.keys.sorted().compactMap { line in
            guard let item = grouped[line]?.first else { return nil }
            return EditorLaunch(line: line, name: item.editor + " · " + item.name) { openEditor(item) }
        }
    }
    #endif

    private func openEditor(_ item: ProjectContent.Item) {
        guard !creative.mediaInput.committing, package != nil, !indexing, !compiling else { return }
        if selectedPath != item.path { choose(item.path) }
        guard selectedPath == item.path, !conflict else { return }
        contentSource = nil
        creative.present(item)
    }

    private func applyVisualChange(_ entry: ProjectContent, path: String, replacement: String) throws -> SourceDraft {
        guard let package, !indexing, !compiling, !conflict, let expected = entry.sources[path] else {
            throw EditableSource.Failure.stale
        }
        guard let selected = creative.item else { throw EditableSource.Failure.stale }
        do {
            try entry.checkVisualEdit(selected, writing: path, in: package, active: selectedPath, draft: draft)
        } catch {
            contentScan = UUID()
            throw error
        }
        if path != selectedPath { choose(path) }
        guard path == selectedPath, !conflict, text.utf8.elementsEqual(expected.utf8) else { throw EditableSource.Failure.stale }
        var next = draft
        next.replace(replacement)
        recordChange(next)
        return draft
    }

    private var navigator: EditorConfiguration.Navigator {
        let preferred = creative.content?.configuration.navigator ?? .files
        #if os(macOS) && canImport(ShakerProjectLibrary)
        return embedded.flatMap { $0.shelf.navigators[$0.tag] } ?? preferred
        #else
        return navigatorMode ?? preferred
        #endif
    }

    private var detail: ProjectDetail {
        guard package != nil else { return .source }
        guard let content = creative.content else { return .documents }
        return ProjectDetail(configuration: content.configuration, navigator: navigator,
                             offersGallery: !content.gallery.isEmpty || creative.canCreateMedia,
                             path: selectedPath, requestedSource: contentSource)
    }

    private var showingSource: Bool { detail != .documents }

    private func beginMedia() {
        guard !compiling, !indexing, !conflict, !creative.presented, flushEdits(),
              !indexing, let package, !package.hasDraft("Package.swift"),
              !package.hasDraft("Editor.swift") else { return }
        createdMedia = nil
        addingMedia = true
    }

    private func finishMedia() {
        guard let creation = createdMedia else { return }
        createdMedia = nil
        guard let current = package, current.directory.identity == creation.package.directory.identity else { return }
        do {
            let updated = try current.adoptingIndex(of: creation.package)
            self.package = updated
            let scan = UUID()
            contentScan = scan
            #if os(iOS) && canImport(ShakerProjectLibrary)
            mobileItems = ProjectTreeItem.tree(paths: updated.paths, inventory: updated.inventory, summary: updated.summary)
            #endif
            guard !compiling, !indexing, !conflict, flushEdits() else { return }
            choose(creation.path)
            if selectedPath == creation.path {
                openingMedia = (scan, creation.path)
            }
        } catch {
            status = "The file was created. Refresh Files to open it. " + error.localizedDescription
        }
    }

    @ViewBuilder private var mediaPanel: some View {
        if let package {
            NewMediaPanel(package: package, showsSource: creative.showsSource, created: { result in
                createdMedia = result
                addingMedia = false
            }, cancel: { addingMedia = false })
            #if os(macOS)
            .frame(width: 460)
            #endif
        }
    }

    private func prepareEditors() async {
        guard let package else { return }
        let scan = contentScan
        creative.newMedia = beginMedia
        creative.write = applyVisualChange
        creative.history = history
        creative.prepareAsset = { path in
            guard path == selectedPath, !conflict, !indexing, !compiling, flushEdits(),
                  let current = self.package else { throw EditableSource.Failure.stale }
            return current
        }
        creative.reviewingSource = { path, text in
            path == selectedPath && !conflict && !indexing && !compiling &&
                self.package?.unsavedCount == 0 && draft.text.utf8.elementsEqual(text.utf8)
        }
        creative.adoptAsset = { scan in
            guard !conflict, !indexing, !compiling, let current = self.package else {
                throw EditableSource.Failure.stale
            }
            let updated = try current.adoptingIndex(of: scan)
            self.package = updated
            contentScan = UUID()
            #if os(iOS)
            mobileItems = ProjectTreeItem.tree(paths: updated.paths, inventory: updated.inventory, summary: updated.summary)
            #endif
            return updated
        }
        creative.chooseSource = { source in
            choose(source)
            #if os(macOS) && canImport(ShakerProjectLibrary)
            revealSelection()
            #elseif os(iOS) || os(Linux) || os(Windows)
            navigatorMode = .files
            #if os(iOS)
            mobileColumn = .detail
            #endif
            #endif
        }
        await creative.refresh(folder: package, path: project == nil ? "" : selectedPath, draft: draft,
                               typing: draft.isTyping, rescan: loadedScan != scan)
        guard !Task.isCancelled, scan == contentScan else { return }
        loadedScan = scan
        if let pending = openingMedia {
            openingMedia = nil
            guard pending.scan == scan, pending.path == selectedPath,
                  let new = creative.content?.items(in: pending.path).first(where: { $0.mode == .media })
            else { return }
            creative.present(new)
        }
    }

    @ViewBuilder private var openWith: some View {
        if showingSource && creative.content?.items(in: selectedPath).isEmpty == false {
            Menu {
                CreativeOptions(session: creative, path: selectedPath, open: openEditor)
            } label: {
                Label("Open With", systemImage: "square.and.pencil")
            }
            .help("Open With")
            .accessibilityIdentifier("open-with")
        }
    }

    private func chooseProductFromContent(_ name: String) {
        guard !indexing, !compiling, creative.showsSource, let folder = package,
              let source = folder.openingSource(for: name) else { return }
        if project == nil || source != selectedPath { choose(source) }
        guard project != nil, selectedPath == source else { return }
        contentSource = source
        #if os(iOS) && canImport(ShakerProjectLibrary)
        if mobileSize == .compact { mobilePreview = false }
        mobileColumn = .detail
        #endif
        showProduct(name, in: folder)
    }
    #endif

    @ViewBuilder private func connection(_ file: ProjectFile) -> some View {
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        EditorAgentControls(agent: agent, draft: Binding(get: { draft }, set: recordChange),
                            history: history, canUndo: canStep(false), canRedo: canStep(true), file: file.file,
                            available: file.isSwift && !compiling && !conflict && !text.utf8.contains(0),
                            isSource: file.isPlayerSource, live: nil, tools: {
                                #if canImport(ShakerEditor) && canImport(ShakerMedia)
                                Set(creative.content?.configuration.tools.map { $0.id } ?? [])
                                #else
                                []
                                #endif
                            })
        #endif
    }

    #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
    private var automaticLive: Bool {
        let access = DesktopAgentAccess.shared
        guard let file = project?.file, !agent.needsReview(file) else { return false }
        return !access.enabled || access.allowsPreview
    }

    #endif

    #if os(macOS) && canImport(ShakerMCP)
    #if canImport(ShakerProjectLibrary)
    private func leaveEditor(_ action: () -> Void) {
        if canNavigate(nil) { action() }
    }

    private func canNavigate(_ deleting: WebProject?) -> Bool {
        !compiling && confirmLeaving(deleting)
    }

    private func confirmLeaving(_ deleting: WebProject?) -> Bool {
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        guard !creative.mediaInput.committing else { return false }
        #endif
        guard !askingToLeave else { return false }
        flushEdits()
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
            return try changes.resolve(answer, file: &project, draft: draft, package: &package) { candidate in
                var pending: ProjectFile? = candidate
                try saves.flush(file: &pending, draft: SourceDraft(String(decoding: candidate.draft, as: UTF8.self)))
                guard let saved = pending else { throw EditorAutosave.Failure.changed }
                candidate = saved
            }
        } catch {
            if case EditorChanges.Failure.cannotSave(let name, _) = error,
               name == (package == nil ? project?.file.lastPathComponent : selectedPath) {
                saveError = String(describing: error)
            }
            EditorPrompt.failed(error)
            return false
        }
    }

    private struct OutlineInput: Equatable, Sendable {
        let paths: [String]
        let summary: PackageSummary?
        let missing: Set<String>
        let inventory: PackageInventory?
    }

    private var outlineInput: OutlineInput? {
        guard let package else { return nil }
        return OutlineInput(paths: package.paths, summary: package.summary,
                            missing: package.missingDrafts, inventory: package.inventory)
    }

    private func revealSelection() {
        guard let host = embedded, project != nil else { return }
        host.reveal()
        host.shelf.navigators[host.tag] = .files
        let path = savedProjectID != nil ? "App.swift" : selectedPath
        host.shelf.navigator.reveal(.init(host.tag, path.isEmpty ? nil : path))
        host.shelf.revealID = UUID()
    }

    private func outline(_ folder: SwiftPackageFolder) -> MacPackageOutline {
        MacPackageOutline(tag: embedded?.tag ?? "", folder: folder, items: indexedItems,
                          selected: project == nil ? nil : selectedPath,
                          dirtyFile: dirty ? selectedPath : nil, creative: creative,
                          openEditor: openEditor, product: product, chooseProduct: chooseProductFromContent,
                          choose: choose, refresh: {
            guard !indexing, !compiling, flushEdits() else { return }
            open(folder.root)
        })
    }

    @ViewBuilder private var sourceColumn: some View {
        if let file = project {
            VStack(alignment: .leading, spacing: 8) {
                editor(file)
                    .onAppear {
                        if let folder = package, selectedPath.hasPrefix("Sources/"), !text.isEmpty,
                           let probe = ProjectLaunchProbe.current {
                            if folder.root.path == store.examples?.path { probe.didOpenSource(store) }
                            else { probe.didOpenPackage(folder.root, store: store) }
                        }
                    }
            }
        } else if indexing {
            ProgressView("Opening package…")
        } else if !status.isEmpty {
            ContentUnavailableView("Couldn’t Open", systemImage: "folder.badge.questionmark",
                                   description: Text(status))
        } else {
            ContentUnavailableView("Select a Swift file", systemImage: "doc.text")
        }
    }

    private func editorLayout(_ host: EmbeddedProject) -> some View {
        HSplitView {
            sourceColumn
                .frame(minWidth: 300, idealWidth: 470, maxWidth: .infinity, maxHeight: .infinity)
            if previewVisible && showingSource && text.contains("#Preview") {
                swiftPreview
                    .frame(minWidth: 280, idealWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("")
        .navigationSplitViewColumnWidth(min: previewVisible && showingSource && text.contains("#Preview") ? 590 : 340, ideal: 960)
        .toolbar { editorTools }
        .background {
            EditorWindowClose { confirmLeaving(nil) }.frame(width: 0, height: 0)
            if let file = project { connection(file).id(file.file) }
        }
    }

    private var paneActions: ProjectPaneActions {
        ProjectPaneActions(
            previewVisible: previewVisible, canReveal: project != nil && (package != nil || savedProjectID != nil),
            canSearch: sourceIndex != nil && !indexing && !compiling,
            canExport: !indexing && !compiling && !conflict && (project != nil || package != nil),
            canRun: canRunProduct, undo: { history(false) }, redo: { history(true) },
            reveal: revealSelection, quickOpen: { showingQuickOpen = true },
            export: prepareExport,
            togglePreview: { previewVisible.toggle() }, run: launchProduct)
    }

    private func prepareExport() {
        guard !indexing, !compiling, !showingExport, !conflict, flushEdits() else { return }
        guard let package else { showingExport = true; return }
        // Autosave follows the active file, not additions to the directory.
        // A manifest save may already have started this refresh.
        pendingExport = (product, draft.revision)
        if !indexing { open(package.root) }
    }

    @ToolbarContentBuilder private var editorTools: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let folder = package {
                if let summary = folder.summary {
                    productPicker(summary, folder: folder).labelsHidden()
                        .help("Choose a package product")
                } else {
                    Label("Unreadable Manifest", systemImage: "exclamationmark.triangle")
                        .labelStyle(.titleAndIcon).help(SwiftPackageFolder.unsupportedManifest)
                }
            } else if let file = project {
                Text(verbatim: store.projects.first { $0.id == savedProjectID }?.name
                     ?? file.file.deletingPathExtension().lastPathComponent)
            }
        }
        ToolbarItem(placement: .navigation) {
            if compiling {
                ProgressView().controlSize(.small).accessibilityLabel("Building")
            } else if ProjectRunWindow.shared.isOpen {
                Button { ProjectRunWindow.shared.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .accessibilityIdentifier("stop-product").help("Stop (⌘.)")
            } else {
                Button(action: launchProduct) {
                    if package?.summary?.libraries[product] != nil { Label("Build", systemImage: "hammer") }
                    else { Label("Run", systemImage: "play.fill") }
                }
                    .accessibilityIdentifier("run-product").help("Run (⌘R)").disabled(!canRunProduct)
                    .contextMenu { webRunAction }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            openWith
            if DesktopAgentAccess.shared.enabled { ActiveMCPButton() }
            #if canImport(ShakerSourceLinks)
            shareAction
            #endif
            if showingSource {
                Button {
                    previewVisible.toggle()
                } label: {
                    Label(previewVisible ? "Hide Preview" : "Show Preview", systemImage: "rectangle.righthalf.inset.filled")
                }
                .accessibilityIdentifier("toggle-preview")
                .help(previewVisible ? "Hide Preview" : "Show Preview")
            }
        }
    }

    private func indexSources(_ host: EmbeddedProject) async {
        guard let input = outlineInput else { return }
        let (all, visible, search) = await Task.detached(priority: .userInitiated) {
            let all = ProjectTreeItem.tree(paths: input.paths, inventory: input.inventory, summary: input.summary)
            let paths = input.paths + input.missing.sorted()
            let visible = input.missing.isEmpty ? all :
                ProjectTreeItem.tree(paths: paths, inventory: input.inventory, summary: input.summary)
            return (all, visible, ProjectQuickOpen(paths: paths))
        }.value
        guard !Task.isCancelled, input == outlineInput, host.shelf.editorID == editorOwner else { return }
        indexedItems = visible
        navigatorRevision = UUID()
        sourceIndex = search
        host.shelf.cache(all, omission: input.inventory?.omission, for: host.tag)
    }

    private func openChosenSource() {
        guard let choice = quickOpenChoice else { return }
        quickOpenChoice = nil
        if selectedPath != choice { choose(choice) }
        if selectedPath == choice { revealSelection() }
    }

    private func synchronizeOutline(_ host: EmbeddedProject) {
        guard host.shelf.editorID == editorOwner else { return }
        host.shelf.activeOutline = package.map(outline)
    }

    @ViewBuilder private func inWindow(_ host: EmbeddedProject) -> some View {
        editorLayout(host)
            .focusedSceneValue(\.projectPanes, paneActions)
            .sheet(isPresented: $showingQuickOpen, onDismiss: openChosenSource) {
                if let sourceIndex { MacQuickOpen(index: sourceIndex) { quickOpenChoice = $0 } }
            }
            .sheet(isPresented: $showingExport) {
                ProjectExportSheet(package: package, project: project, product: product,
                                   hasUnsavedChanges: unsavedCount != 0, runID: runID, source: text)
            }
            .task(id: outlineInput) { await indexSources(host) }
            .onAppear {
                host.shelf.editorID = editorOwner
                host.shelf.beforeLeaving = canNavigate
                synchronizeOutline(host)
            }
            .onChange(of: product) { _, _ in synchronizeOutline(host) }
            .onChange(of: navigatorRevision) { _, _ in synchronizeOutline(host) }
            .onChange(of: editID) { _, _ in synchronizeOutline(host) }
            .onChange(of: dirty) { _, _ in synchronizeOutline(host) }
            .onChange(of: indexing) { _, _ in
                if !indexing { synchronizeOutline(host) }

            }
            .onDisappear {
                if host.shelf.editorID == editorOwner {
                    host.shelf.beforeLeaving = nil
                    host.shelf.activeOutline = nil
                    host.shelf.editorID = nil
                }
            }
            .onChange(of: canRunProduct,
                      initial: true) { _, ready in
                ShakerActions.shared.projectOpen = ready
            }
            .onChange(of: [product, selectedPath]) { _, _ in
                if let package, project != nil, host.shelf.editorID == editorOwner {
                    host.shelf.remember(tag: host.tag, product: product, source: selectedPath, in: package)
                }
            }
            .onChange(of: ShakerActions.shared.runRequests) { _, _ in
                launchProduct()
            }
    }
    #endif

    #endif

    private func productPicker(_ summary: PackageSummary, folder: SwiftPackageFolder) -> some View {
        Group {
            if summary.products.isEmpty {
                Text("No Product").foregroundStyle(.secondary)
            } else {
                Picker("Product", selection: Binding(get: { product }, set: { choice in
                    #if (os(iOS) || os(macOS)) && canImport(ShakerProjectLibrary)
                    if showingSource, let entry = folder.followingProductEntry(from: product, to: choice,
                                                                               selected: selectedPath),
                       entry != selectedPath {
                        let openedInContent = detail == .productSource
                        choose(entry)
                        guard selectedPath == entry else { return }
                        if openedInContent { contentSource = entry }
                    }
                    #endif
                    showProduct(choice, in: folder)
                })) {
                    ForEach(summary.products) { item in
                        Text(verbatim: item.name).tag(item.name)
                    }
                }
            }
        }
        .accessibilityLabel("Product")
        .accessibilityIdentifier("package-product")
    }

    #if os(iOS) && canImport(ShakerProjectLibrary)
    private func requestMobileDeparture(_ destination: MobileProjectShelf.Destination) {
        guard !compiling, !askingAboutEdits else { return }
        if let edits = EditorChanges.beforeLeaving(flush: { flushEdits() }, inspect: {
            EditorChanges(file: project, draft: draft, package: package)
        }, proceed: { leaveMobileEditor(destination) }) {
            mobileDeparture = (destination, edits)
            discard = true
        }
    }

    private func leaveMobileEditor(_ destination: MobileProjectShelf.Destination) {
        // Opening a destination can still fail. The old editor and its
        // security scope must remain usable until it actually disappears.
        if case .projects = destination {
            disconnectAgent()
            scan?.cancel()
            releaseScope()
            if openMobileProject == nil { dismiss() }
        }
        openMobileProject?(destination)
    }

    private func chooseMobileFile(_ path: String) {
        if package != nil { choose(path) }
        guard project != nil, selectedPath == path || package == nil else { return }
        if mobileSize == .compact { mobilePreview = false }
        mobileColumn = .detail
    }

    @ViewBuilder private func mobileRow(_ item: ProjectTreeItem) -> some View {
        if item.isSource {
            Label(item.name, systemImage: item.isManifest ? "shippingbox" : "swift")
                .lineLimit(1).truncationMode(.middle)
                .fontWeight(selectedPath == item.path ? .semibold : .regular)
                .id(item.path)
                .tag(item.path)
                .accessibilityIdentifier("source-" + item.path)
        } else if item.isDependency {
            Label {
                Text(verbatim: item.name).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: item.children == nil ? "books.vertical" : "shippingbox").foregroundStyle(.secondary)
            }
            .lineLimit(1).selectionDisabled()
        } else {
            Label(item.name, systemImage: item.isResource ? "doc" : "folder")
                .lineLimit(1).selectionDisabled()
        }
    }

    private var mobileFiles: some View {
        ScrollViewReader { reader in
            mobileList
                .task(id: mobileColumn) {
                    guard mobileColumn == .sidebar, !selectedPath.isEmpty, filter.isEmpty else { return }
                    await Task.yield()
                    if !Task.isCancelled { reader.scrollTo(selectedPath, anchor: .center) }
                }
        }
    }

    // Back clears the compact selection. Keep the draft open so the same
    // file can be picked again without loading it from disk.
    private var mobileSelection: Binding<String?> {
        Binding(get: {
            guard let project, mobileSize != .compact || mobileColumn == .detail else { return nil }
            return package == nil ? project.file.lastPathComponent : selectedPath
        }, set: { path in
            if let path { chooseMobileFile(path) }
            else if mobileSize == .compact { mobileColumn = .sidebar }
        })
    }

    private var mobileNavigator: Binding<EditorConfiguration.Navigator> {
        Binding(get: { navigatorMode ?? creative.content?.configuration.navigator ?? .files },
                set: { navigatorMode = $0 })
    }

    private var mobileList: some View {
        List(selection: mobileSelection) {
            if package != nil { ContentNavigationMode(value: mobileNavigator).selectionDisabled() }
            if let folder = package, mobileNavigator.wrappedValue == .content {
                CreativeDocuments(session: creative, query: filter, open: openEditor)
                if let products = folder.summary?.products, creative.showsSource {
                    Section("Products") {
                        ForEach(products.filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }) { item in
                            Button {
                                chooseProductFromContent(item.name)
                            } label: {
                                Label(ProjectContent.displayName(item.name),
                                      systemImage: item.kind == .executable ? "app" : "books.vertical")
                            }
                        }
                    }
                }
            } else if indexing && mobileItems.isEmpty { ProgressView("Opening package…") }
            else if package == nil && !status.isEmpty { Text(status) }
            else {
                let rows = ProjectTreeItem.filtered(mobileItems, filter: filter)
                if !filter.isEmpty {
                    // A matching descendant should be a tap away, even if its
                    // parent was collapsed before the search.
                    let matches = (package?.paths ?? mobileItems.map(\.path)).filter {
                        $0.localizedStandardContains(filter)
                    }
                    ForEach(matches, id: \.self) { path in
                        Label(path, systemImage: path == "Package.swift" ? "shippingbox" : "swift")
                            .lineLimit(2).truncationMode(.middle).tag(path)
                    }
                } else {
                    PackageBranches(items: rows, revealed: selectedPath, request: editID) { item in
                        mobileRow(item)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(package?.root.lastPathComponent ?? "Sources")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter, prompt: "Find a file")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    requestMobileDeparture(.projects)
                } label: { Label("Projects", systemImage: "chevron.backward") }
                .disabled(compiling)
            }
            if let folder = package {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if flushEdits() { open(folder.root) }
                    } label: { Label("Refresh Files", systemImage: "arrow.clockwise") }
                    .disabled(indexing || compiling)
                }
            }
        }
    }

    private var mobileEditor: some View {
        NavigationSplitView(columnVisibility: $mobileVisibility, preferredCompactColumn: $mobileColumn) {
            mobileFiles
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if let file = project {
                    if !mobilePreview || !showingSource || !text.contains("#Preview") || mobileSize != .compact {
                        VStack(alignment: .leading, spacing: 0) { editor(file) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if mobilePreview && showingSource && text.contains("#Preview") {
                        if mobileSize != .compact { Divider() }
                        swiftPreview.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    }
                } else if indexing {
                    ProgressView("Opening package…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("Select a Swift file", systemImage: "doc.text", description: Text(status))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let folder = package, let summary = folder.summary {
                        productPicker(summary, folder: folder).labelsHidden().pickerStyle(.menu).disabled(compiling)
                    } else if package != nil {
                        Text("No Product").foregroundStyle(.secondary)
                    } else if let id = savedProjectID, let name = store.projects.first(where: { $0.id == id })?.name {
                        Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    openWith
                    if compiling { ProgressView().accessibilityLabel("Building") }
                    else if libraryNeedsSwiftPM {
                        Text("Needs SwiftPM").font(.caption).foregroundStyle(.secondary)
                    }
                    else {
                        Button(action: launchProduct) {
                            if package?.summary?.libraries[product] != nil { Label("Build", systemImage: "hammer") }
                            else { Label("Run", systemImage: "play.fill") }
                        }
                            .disabled(!canRunProduct)
                            .accessibilityIdentifier("run-product")
                            .contextMenu { webRunAction }
                    }
                    if showingSource {
                        Button { mobilePreview.toggle() } label: {
                            Label(mobilePreview ? "Hide Preview" : "Show Preview", systemImage: "rectangle.righthalf.inset.filled")
                        }
                        .accessibilityIdentifier("toggle-preview")
                    }
                    #if canImport(ShakerSourceLinks)
                    shareAction
                    #endif
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: mobileShelf?.request?.id, initial: true) { _, _ in
            guard let request = mobileShelf?.request else { return }
            mobileShelf?.request = nil
            requestMobileDeparture(request.destination)
        }
        .confirmationDialog(discardTitle, isPresented: $discard, titleVisibility: .visible,
                            presenting: mobileDeparture) { pending in
            Button("Discard Changes", role: .destructive) {
                do {
                    if try pending.edits.resolve(.discard, file: &project, draft: draft, package: &package) {
                        leaveMobileEditor(pending.destination)
                    }
                } catch { mobileShelf?.error = String(describing: error) }
            }
            Button("Keep Editing", role: .cancel) {}
        }
        .onChange(of: discard) { _, showing in
            if !showing { mobileDeparture = nil }
        }
    }
    #endif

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
                            #if os(Linux) || os(Windows)
                            Spacer()
                            openWith
                            #endif
                        }
                    } else {
                        Text(verbatim: fileLabel(file)).font(.caption).lineLimit(2)
                    }
                    #if os(Linux) || os(Windows)
                    if let folder = package {
                        HStack {
                            if let summary = folder.summary { productPicker(summary, folder: folder) }
                            desktopActions(folder)
                        }
                    }
                    #endif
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
                        flushEdits()
                        if unsavedCount > 0 { discard = true } else { disconnectAgent(); dismiss() }
                    }.disabled(compiling)
                }
                #if os(Linux) || os(Windows)
                ToolbarItem(placement: .confirmationAction) {
                    if package == nil, project?.isPlayerSource == true {
                        Button("Run", action: run).disabled(compiling || conflict)
                    }
                }
                #endif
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
        } else {
            compactEditor
        }
        #elseif os(iOS) && canImport(ShakerProjectLibrary)
        mobileEditor
        #else
        compactEditor
        #endif
    }

    var body: some View {
        content
        .task(id: draft.revision) { @MainActor in await autosave() }
        #if os(iOS) || os(macOS)
        .task(id: [editID.uuidString, draft.revision]) { await scanPreviews() }
        #endif
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        .task(id: [contentScan.uuidString, draft.revision, selectedPath]) { await prepareEditors() }
        .onChange(of: navigator) { _, _ in contentSource = nil }
        .onDisappear { creative.invalidate() }
        .sheet(isPresented: $addingMedia, onDismiss: finishMedia) { mediaPanel }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { creative.presented }, set: { creative.presented = $0 })) {
            CreativeEditor(session: creative)
                .presentationDetents([.large])
                .interactiveDismissDisabled(creative.mediaInput.pending || creative.movingOriginal)
        }
        #elseif os(Linux) || os(Windows)
        .fullScreenCover(isPresented: Binding(get: { creative.presented }, set: { if !$0 { creative.dismiss() } })) {
            VStack(alignment: .leading, spacing: 0) {
                Button("Back to Project") {
                    guard creative.mediaInput.canLeave() else { return }
                    creative.dismiss()
                    returnToFiles()
                }
                .padding(10)
                .disabled(creative.savingAsset || creative.movingOriginal || creative.mediaInput.committing)
                CreativeEditor(session: creative)
            }
            // The full-screen editor owns its whole canvas. A click between
            // controls must not discard an in-progress crop or another draft.
            .interactiveDismissDisabled()
        }
        #endif
        #endif
        #if os(iOS) || os(macOS)
        .onChange(of: phase) { _, state in
            if state != .active { flushEdits() }
        }
        #endif
        #if os(macOS) && canImport(ShakerProjectLibrary)
        .frame(minWidth: previewVisible && showingSource && text.contains("#Preview") ? 816 : 570, idealWidth: 1240, minHeight: 480, idealHeight: 780)
        #else
        .windowSheetFrame(minWidth: 720, minHeight: 560)
        #endif
        .interactiveDismissDisabled(unsavedCount > 0 || compiling)
        .sheet(isPresented: Binding(get: { diagnostics != nil }, set: { if !$0 { diagnostics = nil } })) {
            BuildDiagnosticsSheet(diagnostics: diagnostics ?? "")
        }
        #if (os(macOS) || os(iOS))
        .sheet(isPresented: Binding(get: { webRun != nil }, set: { if !$0 { webRun = nil } })) {
            WebRunSheet(url: webRun, title: store.projects.first { $0.id == savedProjectID }?.name ?? "Project")
        }
        #endif
        #if canImport(ShakerSourceLinks)
        .sheet(item: $linkRequest) { _ in fileLink }
        #endif
        #if os(iOS) || os(Windows)
        .alert("Build Succeeded", isPresented: Binding(
            get: { builtLibrary != nil }, set: { if !$0 { builtLibrary = nil } }
        )) {
            Button("OK") { builtLibrary = nil }
        } message: {
            Text(verbatim: (builtLibrary ?? "") + " compiled successfully. Choose an executable to run it.")
        }
        #endif
        #if os(Windows)
        .fullScreenCover(isPresented: Binding(get: { terminal != nil }, set: { if !$0 { closeTerminal() } })) {
            if let session = terminal {
                VStack {
                    HStack {
                        Text(verbatim: session.title).font(.headline)
                        Spacer()
                        Button("Close", action: closeTerminal)
                    }.padding(.horizontal)
                    AppleCommandTerminal(command: session.command)
                }
                .id(session.id)
                .onDisappear { session.command.stop() }
            }
        }
        #endif
        #if os(iOS)
        .sheet(item: $application, onDismiss: { application?.stop(); application = nil }) { instance in
            RunningProject(instance: instance) {
                instance.stop()
                application = nil
            }
            .onDisappear { instance.stop() }
            .presentationDetents([.large])
        }
        #else
        .runCover(isPresented: $running)
        #endif
        .task {
            if let savedProjectID, !openedInitialFolder {
                openedInitialFolder = true
                #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
                let runOnOpen = takeStartupRun?(savedProjectID) == true
                #endif
                do {
                    let file = try ProjectCopies.savedFile(id: savedProjectID, in: ShakerFiles.root)
                    edit(file, savedID: savedProjectID)
                    #if os(iOS)
                    mobileItems = ProjectTreeItem.tree(paths: [file.file.lastPathComponent])
                    mobileColumn = .detail
                    #endif
                    #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
                    if runOnOpen { launchProduct() }
                    #endif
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
                if !compiling && !running && !askingAboutEdits {
                    if dirty, !conflict, saveError != nil {
                        await autosave(retry: true)
                    } else if !conflict {
                        await refresh()
                    }
                }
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
            if linkRequest != nil { return }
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
            let folder = try ProjectTemplate.app.create(at: parent.appendingPathComponent(appName, isDirectory: true))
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
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        guard !creative.mediaInput.committing else { return }
        #endif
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
        #elseif os(iOS) && canImport(ShakerProjectLibrary)
        let library = mobileShelf?.library
        let record = mobileShelf?.current
        let chosen = mobileShelf?.chosen
        #endif
        let task = Task.detached(priority: .userInitiated) { () throws -> SwiftPackageFolder? in
            if let existing { return try existing.refreshed() }
            #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
            if let library, let record {
                if record.directoryIdentity == nil, let chosen,
                   chosen.url.path.utf8.elementsEqual(record.path.utf8) {
                    try chosen.check()
                    return try SwiftPackageFolder(opening: chosen, includingResources: true)
                }
                return try library.reopen(record, granted: url, includingResources: true)
            }
            #endif
            return try SwiftPackageFolder(opening: url, includingResources: true)
        }
        scan = task
        Task { @MainActor in
            defer {
                indexing = false
                scan = nil
                if rescanManifest, !task.isCancelled, let folder = package {
                    rescanManifest = false
                    open(folder.root)
                }
                #if os(macOS) && canImport(ShakerProjectLibrary)
                if !indexing { pendingExport = nil }
                #endif
            }
            do {
                let folder = try await task.value
                guard !task.isCancelled else { return }
                if let scanned = folder {
                    let folder = try package?.adoptingIndex(of: scanned) ?? scanned
                    if existing == nil { projectHistory = ProjectHistory() }
                    package = folder
                    contentScan = UUID()
                    showProduct(product, in: folder)
                    repository = folder.repository?.lastPathComponent
                    status = ""
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing == nil && !created {
                        indexing = false
                        if let choice = record?.product { showProduct(choice, in: folder) }
                        if let source = folder.openingSource(for: product, restoring: record?.source) {
                            choose(source)
                        }
                    }
                    if existing == nil, let host = embedded, let request = host.shelf.destination,
                       request.tag == host.tag {
                        host.shelf.destination = nil
                        indexing = false
                        choose(request.path)
                    }
                    #elseif os(iOS) && canImport(ShakerProjectLibrary)
                    mobileItems = ProjectTreeItem.tree(paths: folder.paths, inventory: folder.inventory, summary: folder.summary)
                    if existing == nil {
                        indexing = false
                        if let choice = record?.product { showProduct(choice, in: folder) }
                        if let candidate = folder.openingSource(for: product, restoring: record?.source) {
                            choose(candidate)
                            if project != nil { mobileColumn = .detail }
                        }
                    }
                    #endif
                    if created {
                        do {
                            let path = folder.openingSource(for: product, restoring: nil) ?? "Package.swift"
                            let entry = try folder.open(path)
                            selectedPath = path
                            edit(entry)
                        } catch { status = String(describing: error) }
                    }
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing != nil, let request = pendingExport, !rescanManifest,
                       embedded?.shelf.editorID == editorOwner {
                        guard !conflict, !askingAboutEdits else { return }
                        guard request.product == product, request.revision == draft.revision,
                              project == nil || folder.paths.contains(where: { $0.utf8.elementsEqual(selectedPath.utf8) })
                        else {
                            status = "The project changed. Review the selected product and file, then choose Export again."
                            return
                        }
                        showingExport = true
                    }
                    #endif
                    return
                }
                let file = try ProjectFile(opening: url)
                guard file.isSwift else {
                    status = "Choose a Swift file or a package folder."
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
        let next = folder.summary?.preferredProduct(name) ?? ""
        product = next
    }

    private func packageBrowser(_ folder: SwiftPackageFolder) -> some View {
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
                #if os(Linux) || os(Windows)
                desktopActions(folder)
                #endif
            } else {
                Text(SwiftPackageFolder.unsupportedManifest).font(.footnote)
            }
            #if os(Linux)
            Text("SwiftUI uses the bundled compiler. Terminal builds require Swift and your approval.")
                .font(.footnote)
            #elseif os(Windows)
            Text(verbatim: DesktopCompiler.packageCapabilities)
                .font(.footnote)
            #else
            Text("Browse and edit package sources. Shaker won’t run the manifest or fetch dependencies.")
                .font(.footnote)
            #endif
            if folder.unsavedCount > 0 {
                Text(folder.unsavedCount == 1 ? "1 unsaved file" : "\(folder.unsavedCount) unsaved files").font(.footnote)
            }
            if !status.isEmpty { Text(status).font(.footnote) }
            #if os(Linux) || os(Windows)
            let navigator = Binding(get: { navigatorMode ?? creative.content?.configuration.navigator ?? .files },
                                    set: { navigatorMode = $0 })
            ContentNavigationMode(value: navigator)
            if navigator.wrappedValue == .content {
                filterBar(folder)
                List {
                    CreativeDocuments(session: creative, query: filter, open: openEditor)
                    if let products = folder.summary?.products, creative.showsSource {
                        Section("Products") {
                            ForEach(products.filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }) { item in
                                Button { chooseProductFromContent(item.name) } label: {
                                    Label(ProjectContent.displayName(item.name),
                                          systemImage: item.kind == .executable ? "app" : "books.vertical")
                                        .editorLabelStyle()
                                }
                            }
                        }
                    }
                }
            } else {
                DesktopFileOutline(folder: folder, navigator: $fileNavigation, query: $filter,
                                   refresh: { open(folder.root) }, choose: choose)
            }
            #else
            filterBar(folder)
            fileList(folder)
            #endif
        }
    }

    private func filterBar(_ folder: SwiftPackageFolder) -> some View {
        HStack {
            TextField("Filter", text: $filter).plainTextEntry()
            Button("Refresh Files") { open(folder.root) }
                .accessibilityIdentifier("refresh-package-files")
        }
    }

    @ViewBuilder private func fileList(_ folder: SwiftPackageFolder) -> some View {
        let missing = folder.missingDrafts
        let matches = (missing.sorted() + folder.paths).filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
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

    private func suspendDraft(opening path: String? = nil) {
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        // The old view task may still be scanning the latest edit or Undo.
        // In that case rebuild from the saved sources after the file switch.
        if creative.content?.includes(draft, at: selectedPath) != true { contentScan = UUID() }
        #endif
        projectHistory.suspend(draft, at: selectedPath, opening: path)
    }

    private func choose(_ name: String) {
        #if canImport(ShakerEditor) && canImport(ShakerMedia)
        guard !creative.mediaInput.committing else { return }
        #endif
        guard !indexing, !compiling, project == nil || name != selectedPath,
              flushEdits(), var folder = package else { return }
        do {
            // Only move ownership after both operations succeed. A missing or
            // replaced target must leave the visible draft and its agent intact.
            if var previous = project {
                previous.draft = Data(text.utf8)
                try folder.storeDraft(previous, at: selectedPath)
            }
            let missing = folder.missingDrafts.contains(name)
            let file = try folder.beginEditing(name)
            if project != nil { suspendDraft(opening: name) }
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
        let contents = String(decoding: file.draft, as: UTF8.self)
        draft = package == nil ? SourceDraft(contents) : projectHistory.restore(selectedPath, contents: contents)
        status = ""
        conflict = false
        saveError = nil
        copyError = nil
    }

    private func returnToFiles() {
        guard !compiling, flushEdits(), var file = project, package != nil else { return }
        file.draft = Data(text.utf8)
        do { try package?.storeDraft(file, at: selectedPath) }
        catch {
            status = String(describing: error)
            return
        }
        suspendDraft()
        clearEditor()
    }

    private func clearEditor() {
        disconnectAgent()
        editID = UUID()
        project = nil
        #if os(Linux) || os(Windows)
        if let package, !selectedPath.isEmpty {
            fileNavigation.reveal(.init(package.directory.identity, selectedPath))
        }
        // Keep the empty draft out of the content index after leaving a file.
        selectedPath = ""
        #endif
        draft = SourceDraft()
        status = ""
    }

    private func refresh() async {
        guard let opened = project, saves.pending == nil, !askingAboutEdits else { return }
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
        guard !Task.isCancelled, request == editID, project?.original == opened.original,
              saves.pending == nil, !askingAboutEdits else { return }
        do {
            let file = try read.get()
            if file.original != opened.original {
                guard !dirty || text.utf8.elementsEqual(file.original) else { throw ProjectError.conflict }
                project = file
                disconnectAgent()
                if !text.utf8.elementsEqual(file.original) {
                    projectHistory.forget(selectedPath)
                    contentScan = UUID()
                    draft = SourceDraft(String(decoding: file.original, as: UTF8.self))
                }
                if selectedPath == "Package.swift", let folder = package { open(folder.root) }
                status = ""
                saveError = nil
                copyError = nil
            } else if conflict { status = "" }
            conflict = false
        } catch {
            if case ProjectError.conflict = error { saveFailed(error) }
            else if dirty { saveFailed(error) }
            else { status = "Couldn’t refresh this file. " + String(describing: error) }
        }
    }

    private var askingAboutEdits: Bool {
        #if os(macOS) && canImport(ShakerProjectLibrary)
        askingToLeave || reloadChoice
        #else
        discard || reloadChoice
        #endif
    }

    // Always settle the previous save, even if Undo has returned the editor
    // to its old baseline. A completed write may just have moved that base.
    private func autosave(retry: Bool = false) async {
        let request = editID
        let revision = draft.revision
        do {
            if let prior = saves.pending {
                await prior.wait()
                guard !Task.isCancelled, request == editID else { return }
                if try saves.finish(prior, file: &project) { didSave() }
            }
            if !dirty && !conflict { saveError = nil }
            guard !Task.isCancelled, !askingAboutEdits, !conflict, saveError == nil || retry, dirty else { return }
            if draft.isTyping && !retry { try await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled, request == editID, revision == draft.revision, !conflict, saveError == nil || retry,
                  !askingAboutEdits, let file = project, let write = try saves.begin(file: file, draft: draft)
            else { return }
            await write.wait()
            guard request == editID, write === saves.pending else { return }
            if try saves.finish(write, file: &project) { didSave() }
        } catch is CancellationError {
            return
        } catch { saveFailed(error) }
    }

    @discardableResult
    private func flushEdits(retry: Bool = false) -> Bool {
        guard project != nil else { return true }
        guard saves.pending != nil || dirty else { return true }
        guard !conflict, saveError == nil || retry else { return false }
        do {
            try saves.flush(file: &project, draft: draft)
            didSave()
            return true
        } catch {
            saveFailed(error)
            return false
        }
    }

    private func didSave() {
        if !dirty { draft.endTyping() }
        saveError = nil
        copyError = nil
        status = ""
        if selectedPath == "Package.swift", let package {
            if indexing { rescanManifest = true } else { open(package.root) }
        }
    }

    private func saveFailed(_ error: any Error) {
        if case ProjectError.conflict = error {
            disconnectAgent()
            conflict = true
            status = "Autosave paused. The file changed on disk. Your edits are still here."
        } else {
            saveError = "Autosave paused. " + ((error as? ProjectError)?.description ?? error.localizedDescription)
        }
    }

    private func reviewDiskCopy() {
        guard var file = project, saves.pending == nil else { return }
        do {
            file.draft = file.original
            try file.refresh()
            diskChoice = file
            reloadChoice = true
        } catch {
            status = "Couldn’t read the disk copy. Your edits are still here. " + String(describing: error)
        }
    }

    private func replaceReviewedVersion() {
        guard let diskChoice, project?.file == diskChoice.file, saves.pending == nil else { return }
        // This is the version the user agreed to replace. A further change
        // goes through the regular conflict check under the save lock.
        self.diskChoice = nil
        project = diskChoice
        conflict = false
        saveError = nil
        status = ""
        editID = UUID()
        flushEdits(retry: true)
    }

    private func reloadFromDisk() {
        diskChoice = nil
        guard var file = project, saves.pending == nil else { return }
        do {
            file.draft = file.original
            try file.refresh()
            let id = runID
            edit(file, savedID: id)
            if selectedPath == "Package.swift", let package { open(package.root) }
        } catch {
            status = "Couldn’t read the disk copy. Your edits are still here. " + String(describing: error)
        }
    }

    #if os(macOS) && canImport(ShakerProjectLibrary)
    private func saveDraftCopy(_ file: ProjectFile) {
        let panel = NSSavePanel()
        panel.title = "Save a Copy"
        panel.nameFieldStringValue = file.file.deletingPathExtension().lastPathComponent + " Copy.swift"
        panel.allowedContentTypes = [.swiftSource]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard url.resolvingSymlinksInPath() != file.file.resolvingSymlinksInPath(),
                  !FileManager.default.fileExists(atPath: url.path) else {
                copyError = "Choose a new name to keep both versions."
                return
            }
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            copyError = "Copy saved to " + url.lastPathComponent + ". The original is unchanged."
        } catch { copyError = "Couldn’t save the copy. " + error.localizedDescription }
    }
    #endif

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

    #if (os(macOS) || os(iOS))
    #if os(iOS)
    private var libraryNeedsSwiftPM: Bool {
        guard let summary = package?.summary, summary.libraries[product] != nil else { return false }
        return !summary.canBuildEmbeddedLibrary(product)
    }
    #endif

    private var canRunProduct: Bool {
        guard !compiling, !indexing, !conflict else { return false }
        #if os(iOS)
        guard !libraryNeedsSwiftPM else { return false }
        #endif
        if let package {
            guard selectedPath != "Package.swift" || !dirty else { return false }
            return package.summary?.products.contains(where: { $0.name == product }) == true
        }
        return project?.isPlayerSource == true
    }

    /// Keep the saved app's existing browser run available without a second editor.
    @ViewBuilder private var webRunAction: some View {
        if savedProjectID != nil, package == nil, ShakerHost.service?.supports("web-run") == true {
            Button(action: runSavedAppOnWeb) { Label("Run on the web", systemImage: "globe") }
                .accessibilityIdentifier("run-web")
        }
    }

    private func runSavedAppOnWeb() {
        guard let owner = savedProjectID, owner == runID, package == nil, canRunProduct,
              flushEdits(), let file = project else { return }
        let request = editID
        let source = text
        compiling = true
        Task { @MainActor in
            defer { compiling = false }
            do {
                let program = try ProjectPreview.application(source)
                let url = try await ProjectBuilds.shared.run(project: owner, source: program, onWeb: true) {
                    request == editID && owner == savedProjectID && !conflict
                        && text.utf8.elementsEqual(source.utf8) && file.savedPlayerSource(matching: source) != nil
                }
                if request == editID { webRun = url }
            } catch {
                if request == editID { diagnostics = String(describing: error) }
            }
        }
    }

    private func launchProduct() {
        guard canRunProduct, flushEdits(), !indexing else { return }
        #if os(macOS)
        if let package {
            do {
                let runner = try NativeProductRunner(package: package, product: product)
                #if canImport(ShakerMCP)
                runner.pendingReview = { [agent] in agent.pendingReview }
                #endif
                let paths = package.summary?.sourcePaths(for: product, in: package.paths) ?? []
                let next = ProjectInstance(title: product, paths: paths,
                    content: AnyView(NativeProductPanel(runner: runner)), onStop: { runner.stop() })
                ProjectRunWindow.shared.present(next)
            } catch { diagnostics = error.localizedDescription }
            return
        }
        #endif
        let selected = product
        let request = editID
        let revision = draft.revision
        let folder = package
        let file = project
        let legacyID = folder == nil && runID == savedProjectID ? savedProjectID : nil
        let title = selected.isEmpty ? (store.projects.first { $0.id == legacyID }?.name
            ?? file?.file.deletingPathExtension().lastPathComponent ?? "App") : selected
        compiling = true
        Task { @MainActor in
            defer { compiling = false }
            do {
                let (program, result) = try await Task.detached(priority: .userInitiated) {
                    let program: ProjectProgram
                    if let folder, folder.summary?.libraries[selected] != nil {
                        program = try ProjectProgram(package: folder, building: selected, file: file)
                    } else {
                        program = try ProjectProgram(package: folder, product: selected, file: file)
                    }
                    let output = try ProjectCompiler.compileProduct(program)
                    if let legacyID {
                        let checked = try ProjectCopies.savedFile(id: legacyID, in: ShakerFiles.root)
                        guard checked.file == file?.file, checked.original == program.sources["App.swift"] else {
                            throw ProjectProgram.Issue.changed
                        }
                    }
                    return (program, output)
                }.value
                guard request == editID, selected == product, revision == draft.revision, !conflict else { return }
                let paths = program.inputPaths.sorted()
                let next: ProjectInstance
                switch result {
                case .library:
                    #if os(iOS)
                    builtLibrary = title
                    #endif
                    return
                case .command(let wasm):
                    let terminal = CommandInterpreter(wasm: wasm, title: title, resources: program.commandResources)
                    next = ProjectInstance(title: title, paths: paths,
                        content: AnyView(AppleCommandTerminal(command: terminal)), runtime: "Wasm command",
                        onStop: { terminal.stop() })
                case .application(let wasm):
                    next = ProjectInstance(title: title, paths: paths, wasm: wasm, savedProjectID: legacyID)
                }
                #if os(macOS)
                ProjectRunWindow.shared.present(next)
                #else
                application = next
                #endif
            } catch {
                if request == editID {
                    diagnostics = (error as? ProjectError)?.description ?? error.localizedDescription
                }
            }
        }
    }

    private var currentListing: ProjectCanvas.Listing? {
        previewListing?.revision == draft.revision ? previewListing : nil
    }

    private func scanPreviews() async {
        guard project?.isPlayerSource == true, text.contains("#Preview") else {
            previewListing = nil
            return
        }
        let document = editID
        let snapshot = draft
        if snapshot.isTyping { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled else { return }
        let listing = await Task.detached { ProjectCanvas.Listing(snapshot) }.value
        guard !Task.isCancelled, document == editID, snapshot.revision == draft.revision else { return }
        previewListing = listing
    }

    private var previewLaunches: [EditorLaunch] {
        guard let listing = currentListing else { return [] }
        let document = editID
        return listing.choices.prefix(128).map { choice in
            EditorLaunch(line: choice.line, name: "Show " + choice.label, preview: true) {
                guard document == editID, listing.revision == draft.revision,
                      !indexing, !compiling, !conflict else { return }
                previewLaunch = ProjectCanvas.Launch(revision: listing.revision, index: choice.index)
                #if os(iOS)
                mobilePreview = true
                #elseif canImport(ShakerProjectLibrary)
                previewVisible = true
                #endif
            }
        }
    }

    @ViewBuilder private var swiftPreview: some View {
        if let file = project, file.isPlayerSource {
            let name = package == nil ? file.file.lastPathComponent : selectedPath
            let ready = !dirty && !conflict && !indexing && !compiling
            #if os(macOS) && canImport(ShakerMCP)
            // A companion source also participates in the preview build.
            // A manual approval never upgrades an edit-only MCP grant.
            let pending = agent.pendingReview.scoped(to: package, previewing: name, file: file.file)
            let automatic = automaticLive && pending.isEmpty
            let approve: ProjectCanvas.Approval = agent.approve(_:compiled:)
            #else
            let pending = PreviewReview()
            let automatic = true
            let approve: ProjectCanvas.Approval = { _, _ in true }
            #endif
            ProjectCanvas(folder: package, file: file, path: name, draft: draft,
                          inputScan: contentScan, listing: currentListing, launch: $previewLaunch,
                          saved: ready, automatic: automatic, save: { flushEdits() },
                          pending: pending, approve: approve)
                .id(editID)
        } else {
            ContentUnavailableView("Select a SwiftUI View", systemImage: "rectangle.on.rectangle")
        }
    }
    #endif

    #if os(Linux) || os(Windows)
    @ViewBuilder private func desktopActions(_ folder: SwiftPackageFolder) -> some View {
        if let entry = folder.summary?.products.first(where: { $0.name == product }) {
            HStack {
                #if os(Windows)
                if compiling {
                    ProgressView("Building…")
                } else {
                    Button(entry.kind == .library ? "Build" : "Run") { runDesktopProduct() }
                        .accessibilityIdentifier("run-portable-product")
                }
                #else
                if entry.kind == .executable {
                    Button("Run SwiftUI") { runDesktopProduct() }
                        .accessibilityIdentifier("run-swiftui-product")
                }
                Button(entry.kind == .library ? "Build" : "Run in Terminal") {
                    guard flushEdits(), !indexing, let current = package, current.unsavedCount == 0 else { return }
                    do { try LinuxProductApplication.open(current.root, product: product) }
                    catch { diagnostics = error.localizedDescription }
                }
                .accessibilityIdentifier("run-native-product")
                #endif
            }
            .disabled(indexing || compiling || conflict)
        }
    }

    #if os(Windows)
    private func closeTerminal() {
        terminal?.command.stop()
        terminal = nil
    }
    #endif

    private func runDesktopProduct() {
        guard flushEdits(), !indexing, !compiling, !conflict, let folder = package,
              let host = ShakerHost.service as? DesktopHost else { return }
        let selected = product
        let file = project
        let request = editID
        let revision = draft.revision
        compiling = true
        Task { @MainActor in
            defer { compiling = false }
            do {
                #if os(Windows)
                let (program, output) = try await Task.detached(priority: .userInitiated) {
                    let program = try folder.summary?.libraries[selected] != nil
                        ? ProjectProgram(package: folder, building: selected, file: file)
                        : ProjectProgram(package: folder, product: selected, file: file)
                    return (program, try ProjectCompiler.compileProduct(program))
                }.value
                guard request == editID, selected == product, draft.revision == revision, !conflict else { return }
                switch output {
                case .library: builtLibrary = selected
                case .command(let wasm):
                    terminal = Terminal(title: selected, command: CommandInterpreter(
                        wasm: wasm, title: selected, resources: program.commandResources))
                case .application(let wasm):
                    try await host.start(wasm, project: runID)
                    running = true
                }
                #else
                let wasm = try await Task.detached(priority: .userInitiated) {
                    try ProjectCompiler.build(ProjectProgram(package: folder, product: selected, file: file))
                }.value
                guard request == editID, selected == product, draft.revision == revision else { return }
                try await host.start(wasm, project: runID)
                running = true
                #endif
            } catch {
                if request == editID, selected == product, draft.revision == revision, !conflict {
                    diagnostics = error.localizedDescription
                }
            }
        }
    }
    #endif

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
