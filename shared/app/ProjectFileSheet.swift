#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI
#if canImport(Orbit) && (os(macOS) || os(iOS))
import Orbit
import SlalomGame
import ReadingRoom

private struct InstalledExample: Sendable {
    // Use the immutable catalogs shipped with this app. The copies in the
    // project directory are user files and may have been edited or replaced.
    static let orbit = Result { try OrbitExample.bundledFiles(WebProjectStore.orbitCatalog()) }

    let edits: ProjectProgram.ExampleEdits?
    let opening: OrbitOpeningSettings?

    init(_ program: ProjectProgram, liveGravity: Bool, allowSettings: Bool = true,
         draft: (path: String, text: String)? = nil) throws {
        guard let sample = program.example else { edits = nil; opening = nil; return }
        var catalog = sample == .orbit ? try Self.orbit.get() : StarterPackage.files
        opening = sample == .orbit && allowSettings
            ? OrbitOpeningSettings.read(from: program.sources, comparingTo: &catalog) : nil
        edits = program.exampleEdits(comparedTo: catalog, liveGravity: liveGravity, draft: draft)
    }
}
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
    let sidebar: (MacPackageOutline?) -> AnyView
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
    @State private var initiallyRevealed: String?
    @State private var indexedItems: [ProjectTreeItem] = []
    @State private var askingToLeave = false
    @State private var liveRunID: UUID?
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectFile?
    @State private var package: SwiftPackageFolder?
    @State private var selectedPath = ""
    #if os(macOS) && canImport(ShakerMCP)
    @State private var columns = NavigationSplitViewVisibility.all
    #endif
    @State private var editID = UUID()
    @State private var saves = EditorAutosave(
        applicationSupport: ShakerFiles.root.deletingLastPathComponent().resolvingSymlinksInPath())
    @State private var reloadChoice = false
    @State private var diskChoice: ProjectFile?
    @State private var rescanManifest = false
    #if canImport(Orbit) && (os(macOS) || os(iOS))
    // Exploring an inline preview must not replace the running game's
    // Continue checkpoint. Run creates a separate, persistent session.
    @State private var orbitSession = OrbitSession(savesProgress: false)
    @State private var webRun: URL?
    @State private var orbitFolder: String?
    @State private var exampleNotice: (editor: UUID, product: String, message: String)?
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
    private var text: String { draft.text }
    #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
    @State private var agent = LiveEditorAgent()
    @State private var live: LiveFunctionEditor?
    @State private var manualRevision: String?
    @State private var attempt = UUID()
    #endif
    @State private var status = ""
    @State private var conflict = false
    @State private var saveError: String?
    @State private var copyError: String?
    @State private var discard = false
    @State private var diagnostics: String?
    @State private var compiling = false
    @State private var running = false
    #if os(iOS) && canImport(Orbit)
    @State private var application: ProjectInstance?
    @State private var mobilePreview = false
    @State private var mobileColumn = NavigationSplitViewColumn.sidebar
    @State private var mobileVisibility = NavigationSplitViewVisibility.all
    @State private var mobileItems: [ProjectTreeItem] = []
    @Environment(\.horizontalSizeClass) private var mobileSize
    #if canImport(ShakerProjectLibrary)
    var mobileShelf: MobileProjectShelf? = nil
    var backToProjects: (() -> Void)? = nil
    #endif
    #endif
    #if canImport(ShakerSourceLinks)
    // Present the choice and its editor together. A separately presented
    // sheet can otherwise build the first review for the previous choice.
    private enum LinkRequest: Hashable, Identifiable {
        case file
        case orbit(UUID)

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

    #if canImport(ShakerSourceLinks) && canImport(Orbit) && (os(iOS) || os(macOS))
    @ViewBuilder private var shareAction: some View {
        if project?.isPlayerSource == true {
            let source = Button {
                if flushEdits() { linkRequest = .file }
            } label: { Label("Share Swift Source", systemImage: "square.and.arrow.up") }
            if product == "Orbit", package?.paths.contains("Orbit/Abilities/Gravity.swift") == true {
                Menu {
                    Button {
                        if flushEdits() { linkRequest = .orbit(editID) }
                    } label: { Label("Share Orbit Remix", systemImage: "globe.americas") }
                    .accessibilityIdentifier("share-orbit-remix")
                    source
                } label: { Label("Share Orbit or Swift Source", systemImage: "square.and.arrow.up") }
                .help("Share Orbit or Swift source").disabled(compiling || indexing)
            } else {
                source.help("Share Swift source").disabled(compiling)
            }
        }
    }

    private func readOrbitLink(editor: UUID) async throws -> OrbitDocument.Review {
        guard let folder = package, let file = project else { throw ProjectProgram.Issue.changed }
        let revision = draft.revision
        let source = text
        @MainActor func current() -> Bool {
            linkRequest == .orbit(editor) && editID == editor && product == "Orbit" && revision == draft.revision &&
                package?.directory.identity == folder.directory.identity && project?.file == file.file &&
                !indexing && !conflict && saves.pending == nil && unsavedCount == 0
        }
        guard current() else { throw ProjectProgram.Issue.changed }
        if let earlier = ProjectProgram.EarlierOrbit(in: folder, product: product) { throw earlier }
        let review = try await Task.detached(priority: .userInitiated) {
            let saved = try ProjectExport.savedSwiftSources(in: folder, editor: file, text: source)
            return try OrbitDocument.Review(catalog: InstalledExample.orbit.get(), sources: saved)
        }.value
        guard current() else { throw ProjectProgram.Issue.changed }
        return review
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
        CodeEditorView(text: Binding(get: { text }, set: { draft.type($0) }),
                       fileName: file.file.lastPathComponent)
            .id(file.file.path)
            .disabled(compiling)
        #if !os(macOS)
        if compiling { ProgressView("Building…") }
        #endif
    }

    @ViewBuilder private func connection(_ file: ProjectFile) -> some View {
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        EditorAgentControls(agent: agent, draft: $draft, file: file.file,
                            available: file.isSwift && !compiling && !conflict && !text.utf8.contains(0),
                            isSource: file.isPlayerSource && liveProduct?.source != selectedPath,
                            live: liveProduct?.source == selectedPath ? live : nil)
        #if os(Linux)
        if let entry = liveProduct, entry.source == selectedPath { liveControls(entry) }
        #endif
        #endif
    }

    #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
    private var liveProduct: LiveProduct? {
        guard !indexing, selectedPath != "Package.swift" || !dirty else { return nil }
        return LiveProduct.match(package, product: product, path: selectedPath)
    }

    private var automaticLive: Bool {
        let access = DesktopAgentAccess.shared
        guard let file = project?.file, !agent.needsReview(file) else { return false }
        return !access.enabled || access.allowsPreview
    }

    private var liveRevision: String? {
        guard liveProduct?.source == selectedPath, project != nil, !conflict else { return nil }
        return draft.revision
    }

    private var liveRequest: String? {
        guard !compiling, live != nil, let revision = liveRevision,
              automaticLive || manualRevision == revision else { return nil }
        return revision + attempt.uuidString
    }

    private func stopLive() {
        #if os(macOS) && canImport(ShakerProjectLibrary)
        // Stop only the window fed by this editor. Another package can
        // have its own Orbit running while this preview is visible.
        if let liveRunID, ProjectRunWindow.shared.instance?.id == liveRunID {
            ProjectRunWindow.shared.stop()
        }
        liveRunID = nil
        if live != nil { orbitSession = OrbitSession(opening: orbitSession.opening, savesProgress: false) }
        #endif
        live = nil
        manualRevision = nil
    }

    private func applyLive(_ entry: LiveProduct) {
        guard let folder = package, let worker = LiveEditorAgent.worker else { return }
        if product != entry.product { showProduct(entry.product, in: folder) }
        if selectedPath != entry.source || project == nil { choose(entry.source) }
        guard let revision = liveRevision, let file = project?.file,
              selectedPath == entry.source, flushEdits() else { return }
        agent.approve(file)
        if live == nil { live = LiveFunctionEditor(executable: worker, spec: entry.function) }
        manualRevision = revision
        attempt = UUID()
    }

    private func liveStatus(_ entry: LiveProduct, _ live: LiveFunctionEditor, stop: (() -> Void)?) -> some View {
        LiveProductStatus(product: entry, live: live, selectedRevision: liveRevision, automatic: automaticLive,
                          edit: { choose(entry.source) }, apply: { applyLive(entry) }, stop: stop)
    }

    @ViewBuilder private func liveControls(_ entry: LiveProduct) -> some View {
        if let live {
            liveStatus(entry, live, stop: stopLive)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Button("Start Live Preview") { applyLive(entry) }
                    .disabled(indexing || LiveEditorAgent.worker == nil || (selectedPath == entry.source && conflict))
                    .accessibilityIdentifier("start-live-preview")
                #if os(macOS)
                Text("The built-in \(entry.product) preview uses \(entry.function.name) from \(entry.fileName). To try edits to other files, build the package in Xcode or with SwiftPM.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 340, alignment: .leading)
                #else
                Text("Check \(entry.function.name) on sample inputs as you edit.").font(.footnote)
                #endif
            }
        }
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
        columns = .all
        host.shelf.expanded.insert(host.tag)
        initiallyRevealed = selectedPath
        host.shelf.revealID = UUID()
    }

    private func outline(_ folder: SwiftPackageFolder) -> MacPackageOutline {
        MacPackageOutline(folder: folder, items: indexedItems, selected: project == nil ? nil : selectedPath,
                          revealed: initiallyRevealed, revealID: embedded?.shelf.revealID ?? editorOwner,
                          dirtyFile: dirty ? selectedPath : nil, choose: choose, refresh: {
            guard !indexing, !compiling, flushEdits() else { return }
            open(folder.root)
        })
    }

    private var showingLiveRun: Bool {
        guard let liveRunID else { return false }
        return ProjectRunWindow.shared.instance?.id == liveRunID
    }

    @ViewBuilder private var sourceColumn: some View {
        if let file = project {
            VStack(alignment: .leading, spacing: 8) {
                if !previewVisible, showingLiveRun, let entry = liveProduct, let live {
                    liveStatus(entry, live, stop: nil)
                        .disabled(compiling || conflict)
                        .padding(.horizontal, 10).padding(.top, 8)
                }
                editor(file)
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
        NavigationSplitView(columnVisibility: $columns) {
            host.sidebar(package.map(outline))
        } detail: {
            HSplitView {
                sourceColumn
                    .frame(minWidth: 300, idealWidth: 470, maxWidth: .infinity, maxHeight: .infinity)
                if previewVisible {
                    checkedPreview(desktopPreview)
                        .frame(minWidth: 280, idealWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("")
            .navigationSplitViewColumnWidth(min: previewVisible ? 590 : 340, ideal: 960)
            .toolbar { editorTools }
        }
        .navigationSplitViewStyle(.balanced)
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
            canRun: canRunProduct, undo: { draft.undo() }, redo: { draft.redo() },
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
                Button(action: launchProduct) { Label("Run", systemImage: "play.fill") }
                    .accessibilityIdentifier("run-product").help("Run (⌘R)").disabled(!canRunProduct)
                    .contextMenu { webRunAction }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if DesktopAgentAccess.shared.enabled { ActiveMCPButton() }
            #if canImport(ShakerSourceLinks) && canImport(Orbit)
            shareAction
            #endif
            Button {
                previewVisible.toggle()
            } label: {
                Label(previewVisible ? "Hide Preview" : "Show Preview", systemImage: "rectangle.righthalf.inset.filled")
            }
            .accessibilityIdentifier("toggle-preview")
            .help(previewVisible ? "Hide Preview" : "Show Preview")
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
        sourceIndex = search
        host.shelf.cache(all, omission: input.inventory?.omission, for: host.tag)
    }

    private func openChosenSource() {
        guard let choice = quickOpenChoice else { return }
        quickOpenChoice = nil
        if selectedPath != choice { choose(choice) }
        if selectedPath == choice { revealSelection() }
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
                ProjectRunWindow.shared.setEditorVisible(true, for: liveRunID)
            }
            .onDisappear {
                ProjectRunWindow.shared.setEditorVisible(false, for: liveRunID)
                if host.shelf.editorID == editorOwner {
                    host.shelf.beforeLeaving = nil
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

    @ViewBuilder private func game(_ entry: LiveProduct, _ live: LiveFunctionEditor) -> some View {
        #if canImport(ShakerProjectLibrary)
        if entry.product == "Orbit" {
            OrbitScreen(session: orbitSession) { speed, gravity, energy, airborne in
                live.evaluate([speed, gravity, energy, airborne])
            }
        } else {
            entry.screen(live)
        }
        #else
        entry.screen(live)
        #endif
    }

    @ViewBuilder private var desktopPreview: some View {
        if let entry = liveProduct {
            VStack(spacing: 0) {
                liveControls(entry).padding(10)
                if let live {
                    Divider()
                    if showingLiveRun {
                        Button("Show Running Orbit") { ProjectRunWindow.shared.show() }
                            .accessibilityIdentifier("show-running-orbit")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        game(entry, live).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let sample = ProjectProgram.example(in: package, product: product) {
            switch sample {
            case .slalom: SlalomScene()
            case .readingRoom: ReadingRoomView()
            case .orbit: OrbitScreen(session: orbitSession)
            }
        } else if let manifest = package?.summary, !manifest.dependencies.isEmpty,
                  !OrbitExample.usesBundledShaker(manifest) {
            ContentUnavailableView("Package Unavailable", systemImage: "shippingbox",
                description: Text(ProjectProgram.Issue.unsupportedDependency.localizedDescription))
        } else if text.contains("#Preview") {
            swiftPreview
        } else if let file = project, file.isPlayerSource {
            VStack {
                Button("FTLS Preview") { agent.run(file: file.file, draft: $draft) }
                    .disabled(conflict || compiling || LiveEditorAgent.worker == nil)
                if !agent.diagnostic.isEmpty { Text(verbatim: agent.diagnostic).lineLimit(6) }
                EditorPreview(agent: agent, revision: draft.revision)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Select a SwiftUI View", systemImage: "rectangle.on.rectangle")
        }
    }

    #endif

    private func productPicker(_ summary: PackageSummary, folder: SwiftPackageFolder) -> some View {
        Group {
            if summary.products.isEmpty {
                Text("No Product").foregroundStyle(.secondary)
            } else {
                Picker("Product", selection: Binding(get: { product }, set: { choice in
                    #if os(iOS) && canImport(Orbit) && canImport(ShakerProjectLibrary)
                    // Switch entry points with the picker, but keep any
                    // deliberately opened helper or manifest in the editor.
                    let follow = selectedPath == folder.openingSource(for: product)
                    if follow, let entry = folder.openingSource(for: choice), entry != selectedPath {
                        choose(entry)
                        guard selectedPath == entry else { return }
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

    #if os(iOS) && canImport(Orbit) && canImport(ShakerProjectLibrary)
    private func leaveMobileEditor() {
        disconnectAgent()
        scan?.cancel()
        releaseScope()
        if let backToProjects { backToProjects() } else { dismiss() }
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

    private var mobileList: some View {
        List(selection: mobileSelection) {
            if indexing && mobileItems.isEmpty { ProgressView("Opening package…") }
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
                    if flushEdits() { leaveMobileEditor() } else { discard = true }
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

    @ViewBuilder private var mobileCanvas: some View {
        if let example = ProjectProgram.example(in: package, product: product) {
            switch example {
            case .orbit: OrbitScreen(session: orbitSession)
            case .readingRoom: ReadingRoomView()
            case .slalom: SlalomScene()
            }
        } else {
            swiftPreview
        }
    }

    private var mobileEditor: some View {
        NavigationSplitView(columnVisibility: $mobileVisibility, preferredCompactColumn: $mobileColumn) {
            mobileFiles
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                if let file = project {
                    if !mobilePreview || mobileSize != .compact {
                        VStack(alignment: .leading, spacing: 0) { editor(file) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if mobilePreview {
                        if mobileSize != .compact { Divider() }
                        checkedPreview(mobileCanvas).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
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
                    if compiling { ProgressView() }
                    else {
                        Button(action: launchProduct) { Label("Run", systemImage: "play.fill") }
                            .disabled(!canRunProduct)
                            .accessibilityIdentifier("run-product")
                            .contextMenu { webRunAction }
                    }
                    Button { mobilePreview.toggle() } label: {
                        Label(mobilePreview ? "Hide Preview" : "Show Preview", systemImage: "rectangle.righthalf.inset.filled")
                    }
                    .accessibilityIdentifier("toggle-preview")
                    #if canImport(ShakerSourceLinks)
                    shareAction
                    #endif
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .confirmationDialog(discardTitle, isPresented: $discard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { leaveMobileEditor() }
            Button("Keep Editing", role: .cancel) {}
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
                        flushEdits()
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
        } else {
            compactEditor
        }
        #elseif os(iOS) && canImport(Orbit) && canImport(ShakerProjectLibrary)
        mobileEditor
        #else
        compactEditor
        #endif
    }

    var body: some View {
        content
        .task(id: draft.revision) { @MainActor in await autosave() }
        #if os(iOS) || os(macOS)
        .onChange(of: phase) { state in
            if state != .active { flushEdits() }
        }
        #endif
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        .task(id: liveRequest) { @MainActor in
            guard let live, let request = liveRequest else { return }
            let source = draft
            if source.isTyping && manualRevision != source.revision {
                try? await Task.sleep(for: .milliseconds(250))
            }
            await live.update(source) { self.live === live && liveRequest == request }
        }
        #endif
        #if os(macOS) && canImport(ShakerProjectLibrary)
        .frame(minWidth: previewVisible ? 816 : 570, idealWidth: 1240, minHeight: 480, idealHeight: 780)
        #else
        .windowSheetFrame(minWidth: 720, minHeight: 560)
        #endif
        .interactiveDismissDisabled(unsavedCount > 0 || compiling)
        .sheet(isPresented: Binding(get: { diagnostics != nil }, set: { if !$0 { diagnostics = nil } })) {
            BuildDiagnosticsSheet(diagnostics: diagnostics ?? "")
        }
        #if canImport(Orbit) && (os(macOS) || os(iOS))
        .sheet(isPresented: Binding(get: { webRun != nil }, set: { if !$0 { webRun = nil } })) {
            WebRunSheet(url: webRun, title: store.projects.first { $0.id == savedProjectID }?.name ?? "Project")
        }
        #endif
        #if canImport(ShakerSourceLinks)
        .sheet(item: $linkRequest) { request in
            #if canImport(Orbit) && (os(macOS) || os(iOS))
            switch request {
            case .orbit(let editor):
                SourceLinkSheet(readOrbit: { try await readOrbitLink(editor: editor) })
            case .file:
                fileLink
            }
            #else
            fileLink
            #endif
        }
        #endif
        #if os(iOS) && canImport(Orbit)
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
                #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary) && canImport(Orbit)
                let runOnOpen = takeStartupRun?(savedProjectID) == true
                #endif
                do {
                    let file = try ProjectCopies.savedFile(id: savedProjectID, in: ShakerFiles.root)
                    edit(file, savedID: savedProjectID)
                    #if os(iOS) && canImport(Orbit)
                    mobileItems = ProjectTreeItem.tree(paths: [file.file.lastPathComponent])
                    mobileColumn = .detail
                    #endif
                    #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary) && canImport(Orbit)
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
        #elseif os(iOS) && canImport(Orbit) && canImport(ShakerProjectLibrary)
        let library = mobileShelf?.library
        let record = mobileShelf?.current
        let chosen = mobileShelf?.chosen
        #endif
        let task = Task.detached(priority: .userInitiated) { () throws -> SwiftPackageFolder? in
            if let existing { return try existing.refreshed() }
            #if (os(macOS) || (os(iOS) && canImport(Orbit))) && canImport(ShakerProjectLibrary)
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
                    package = folder
                    showProduct(product, in: folder)
                    repository = folder.repository?.lastPathComponent
                    status = ""
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing == nil && !created {
                        indexing = false
                        if let choice = record?.product { showProduct(choice, in: folder) }
                        if product == "Orbit", (record?.source == nil || url == store.orbit),
                           let entry = LiveProduct.match(folder, product: "Orbit", path: "") {
                            showProduct(entry.product, in: folder)
                            choose(entry.source)
                        } else if let source = record?.source, folder.paths.contains(where: { $0.utf8.elementsEqual(source.utf8) }) {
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
                    #elseif os(iOS) && canImport(Orbit) && canImport(ShakerProjectLibrary)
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
                            let path = folder.paths.contains(StarterApp.appEntry) ? StarterApp.appEntry : StarterApp.entry
                            let entry = try folder.open(path)
                            selectedPath = path
                            edit(entry)
                        } catch { status = String(describing: error) }
                    }
                    #if os(macOS) && canImport(ShakerProjectLibrary)
                    if existing == nil, project != nil { initiallyRevealed = selectedPath }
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
        let next = folder.summary?.preferredProduct(name) ?? ""
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        if product != next { stopLive() }
        #endif
        product = next
    }

    private func packageBrowser(_ folder: SwiftPackageFolder) -> some View {
        let missing = folder.missingDrafts
        let matches = (missing.sorted() + folder.paths).filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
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
            #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
            if let previous = project, selectedPath == liveProduct?.source { live?.retain(previous, draft: draft) }
            #endif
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
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        if let restored = live?.restore(file) { draft = restored }
        #endif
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
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        if selectedPath == liveProduct?.source { live?.retain(file, draft: draft) }
        #endif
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

    #if canImport(Orbit) && (os(macOS) || os(iOS))
    private var liveGravityAvailable: Bool {
        #if os(macOS) && canImport(ShakerMCP)
        liveProduct != nil && LiveEditorAgent.worker != nil
        #else
        false
        #endif
    }

    private struct CheckExample: Equatable {
        let editor: UUID
        let product, revision: String
        let active, liveGravity, allowSettings, dirty: Bool
    }

    private var allowPreviewSettings: Bool {
        #if os(macOS) && canImport(ShakerMCP)
        if let package { return !agent.needsReview(package.root.appendingPathComponent(OrbitOpeningSettings.path)) }
        #endif
        return true
    }

    private func prepareOrbit(in folder: SwiftPackageFolder, opening: OrbitOpeningSettings?) {
        if orbitFolder != folder.directory.identity {
            orbitSession = OrbitSession(opening: opening, savesProgress: false)
            orbitFolder = folder.directory.identity
        } else if orbitSession.opening != opening {
            orbitSession.opening = opening
        }
    }

    // Inline examples stay native. Comparing against the installed *copy*
    // would hide edits, and a file list alone cannot identify original bytes.
    private func checkedPreview<Content: View>(_ content: Content) -> some View {
        let check = CheckExample(editor: editID, product: product, revision: draft.revision,
                                 active: phase == .active, liveGravity: liveGravityAvailable,
                                 allowSettings: allowPreviewSettings, dirty: dirty)
        let sample = ProjectProgram.example(in: package, product: check.product)
        return VStack(spacing: 0) {
            if let issue = exampleNotice, issue.product == check.product, issue.editor == check.editor {
                ExampleNotice(message: issue.message)
            }
            if sample == .orbit && orbitFolder != package?.directory.identity {
                ProgressView("Opening Orbit…")
            } else {
                content
            }
        }
        .task(id: check) {
            guard check.active else { return }
            guard let folder = package, let sample else {
                exampleNotice = nil
                return
            }
            let selection = check.dirty ? (path: selectedPath, text: text) : nil
            do {
                if selection != nil { try await Task.sleep(for: .milliseconds(250)) }
                let installed = try await Task.detached(priority: .utility) {
                    let program = try ProjectProgram(package: folder, product: check.product, file: nil)
                    return try InstalledExample(program, liveGravity: check.liveGravity,
                                                allowSettings: check.allowSettings, draft: selection)
                }.value
                guard !Task.isCancelled else { return }
                if sample == .orbit { prepareOrbit(in: folder, opening: installed.opening) }
                exampleNotice = installed.edits.map { (check.editor, check.product, $0.notice) }
            } catch {
                guard !Task.isCancelled else { return }
                if sample == .orbit { prepareOrbit(in: folder, opening: nil) }
                exampleNotice = (check.editor, check.product, "Playing the built-in version. Refresh files to check for changes.")
            }
        }
    }

    private var canRunProduct: Bool {
        guard !compiling, !indexing, !conflict else { return false }
        if let package {
            return package.summary?.executableTargets[product] != nil && (selectedPath != "Package.swift" || !dirty)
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
        let selected = product
        let request = editID
        let revision = draft.revision
        let folder = package
        let file = project
        let legacyID = folder == nil && runID == savedProjectID ? savedProjectID : nil
        let liveGravity = liveGravityAvailable
        let title = selected.isEmpty ? (store.projects.first { $0.id == legacyID }?.name
            ?? file?.file.deletingPathExtension().lastPathComponent ?? "App") : selected
        compiling = true
        Task { @MainActor in
            defer { compiling = false }
            do {
                let (program, installed, wasm) = try await Task.detached(priority: .userInitiated) {
                    let program = try ProjectProgram(package: folder, product: selected, file: file)
                    let installed = try InstalledExample(program, liveGravity: liveGravity)
                    let build = program.example == nil || installed.edits?.canBuild == true
                    let wasm = build ? try ProjectCompiler.build(program) : nil
                    if let legacyID {
                        let checked = try ProjectCopies.savedFile(id: legacyID, in: ShakerFiles.root)
                        guard checked.file == file?.file, checked.original == program.sources["App.swift"] else {
                            throw ProjectProgram.Issue.changed
                        }
                    }
                    return (program, installed, wasm)
                }.value
                guard request == editID, selected == product, revision == draft.revision else { return }
                let paths = program.sources.keys.sorted()
                let next: ProjectInstance
                let edits = installed.edits
                exampleNotice = edits.map { (request, selected, $0.notice) }
                switch wasm == nil ? program.example : nil {
                case .orbit:
                    guard let folder else { throw ProjectProgram.Issue.changed }
                    let session = OrbitSession(opening: installed.opening, directory: folder.directory.identity,
                                               builtIn: store.orbitIdentity)
                    let content: AnyView
                    #if os(macOS) && canImport(ShakerMCP)
                    if let entry = liveProduct, let worker = LiveEditorAgent.worker,
                       let bytes = program.sources[entry.source] {
                        let evaluator = live ?? LiveFunctionEditor(executable: worker, spec: entry.function)
                        let sourceURL = folder.root.appendingPathComponent(entry.source)
                        let input = selectedPath == entry.source ? draft : evaluator.stagedDraft(bytes, at: sourceURL)
                        guard input.text.utf8.elementsEqual(bytes) else { throw ProjectProgram.Issue.changed }
                        let result = await evaluator.update(input) {
                            request == editID && selected == product && revision == draft.revision
                        }
                        guard request == editID, selected == product, revision == draft.revision else { return }
                        switch result {
                        case .installed: break
                        case .superseded: return
                        case .rejected(let message):
                            diagnostics = "\(entry.fileName)\n\n\(message)"
                            return
                        }
                        agent.approve(sourceURL)
                        live = evaluator
                        content = AnyView(OrbitScreen(session: session) { speed, gravity, energy, airborne in
                            evaluator.evaluate([speed, gravity, energy, airborne])
                        })
                    } else { content = AnyView(OrbitScreen(session: session)) }
                    #else
                    content = AnyView(OrbitScreen(session: session))
                    #endif
                    next = ProjectInstance(title: "Orbit", paths: paths, orbit: session, notice: edits?.notice, content: content)
                    #if os(macOS) && canImport(ShakerMCP) && canImport(ShakerProjectLibrary)
                    liveRunID = live == nil ? nil : next.id
                    #endif
                case .slalom:
                    next = ProjectInstance(title: "Slalom", paths: paths, notice: edits?.notice,
                                           content: AnyView(SlalomScene()))
                case .readingRoom:
                    next = ProjectInstance(title: "Reading Room", paths: paths, notice: edits?.notice,
                                           content: AnyView(ReadingRoomView()))
                case nil:
                    guard let wasm else { throw ProjectProgram.Issue.unavailable }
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

    @ViewBuilder private var swiftPreview: some View {
        if let file = project, file.isPlayerSource {
            let name = package == nil ? file.file.lastPathComponent : selectedPath
            let ready = !dirty && !conflict && !indexing && !compiling
            #if os(macOS) && canImport(ShakerMCP)
            // A companion source also participates in the preview build.
            // A manual approval never upgrades an edit-only MCP grant.
            let pending = agent.pendingReview.scoped(to: package, product: product, file: file.file)
            let automatic = automaticLive && pending.isEmpty
            let approve: ProjectCanvas.Approval = agent.approve(_:compiled:)
            #else
            let pending = PreviewReview()
            let automatic = true
            let approve: ProjectCanvas.Approval = { _, _ in true }
            #endif
            ProjectCanvas(folder: package, file: file, product: product, path: name, draft: draft,
                          saved: ready, automatic: automatic, save: { flushEdits() },
                          pending: pending, approve: approve)
                .id(product + "/" + name)
        } else {
            ContentUnavailableView("Select a SwiftUI View", systemImage: "rectangle.on.rectangle")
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
