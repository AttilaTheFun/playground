// Shaker's shared SwiftUI shell. Projects use the local compiler. On
// desktop, people can invite an MCP client from the Swift file editor.

#if canImport(ShakerStudio)
import ShakerStudio
#endif
import AgentUI
import Foundation
import NavigationUI
import SwiftUI
import Isomer
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

/// The views a native host injects where the platform has its own: the run
/// surface (a WasmView on Apple platforms; the run's own window on Linux
/// and Windows) and the code editor. Unset, the shared ones are used (the
/// web page's and Android's run surface, a TextEditor).
public enum ShakerSurfaces {
    // A shell hosted in a separate UI module asks its host to present
    // native surfaces. No SwiftUI types cross that boundary.
    @MainActor static var presentRun: (() -> Void)?
    @MainActor static var presentWeb: ((URL, String) -> Void)?
    @MainActor static var commandAvailability: ((Bool, Bool) -> Void)?
    @MainActor public static var run: ((_ onStopped: @escaping () -> Void) -> AnyView)?
    @MainActor public static var codeEditor: ((_ text: Binding<String>, _ fileName: String) -> AnyView)?
    /// The host's own modifier on the view that shows the run cover, told
    /// whether the cover is up (the Apple host pauses ShakeKit's shake, the
    /// cover's way out).
    @MainActor public static var whileRunning: ((_ content: AnyView, _ running: Bool) -> AnyView)?
}

/// `ShakerSurfaces.whileRunning`, where the host gives one.
private struct HostWhileRunning: ViewModifier {
    let running: Bool

    func body(content: Content) -> some View {
        if let hook = ShakerSurfaces.whileRunning {
            hook(AnyView(content), running)
        } else {
            content
        }
    }
}

/// The app: the shell, given what the host can do.
public struct ShakerRoot: View {
    /// Projects only where the host compiles.
    private let hasProjects = ShakerHost.service?.supportsProjects() ?? false
    @State private var store: WebProjectStore
    @State private var sessions: [String: ProjectSession] = [:]
    /// The project open.
    @State private var selection: String?
    #if canImport(ShakerStudio)
    @State private var studioProject = StudioProject { text, name in
        AnyView(CodeEditorView(text: text, fileName: name))
    }
    #if os(iOS) || os(macOS)
    // Project IDs are single path components. This navigation tag never enters the project store.
    private static let sceneTag = "/studio"
    @AppStorage("dev.isomer.shaker.lastStudio") private var lastStudio: Bool?
    #else
    @State private var showsStudio = false
    #endif
    #endif
    #if os(macOS) && canImport(ShakerProjectLibrary)
    @State private var shelf = MacShelf()
    @State private var requestedProject: (name: String, template: WebTemplate)?
    @AppStorage("dev.isomer.shaker.selectedItem") private var lastItem: String?
    @AppStorage("dev.isomer.shaker.showExamples") private var showExamples = true
    #endif
    #if os(iOS) && canImport(ShakerProjectLibrary)
    @State private var mobileShelf = MobileProjectShelf()
    @State private var returnedToProjects = false
    #endif
    @State private var showNewProject = false
    #if os(WASI)
    @State private var creationError: String?
    @State private var orbitLink = ""
    @State private var reviewingOrbit = false
    @State private var openingOrbit = false
    #endif
    #if canImport(ShakerWorkspace)
    @State private var showProjectFile = false
    @State private var initialFolder: URL?
    @State private var savedProjectID: String?
    @State private var deletingExamples = false
    #endif
    @State private var showSettings = false
    // Keep the pending choice across sheet dismissals. Only an edit sends
    // a command, so opening Settings under a launch override is harmless.
    @State private var nextRenderer: String? = nil
    @AppStorage("dev.isomer.shaker.graphics.projectRenderer") private var projectRenderer = "component"
    /// What the sidebar's search narrows the projects to.
    @State private var search = ""
    /// The project a swipe or the context menu asked to delete, until the
    /// confirmation answers.
    @State private var deleting: WebProject?
    #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
    @State private var history: WebProject?
    @State private var pendingRun: String?
    #endif
    @State private var columns: NavigationSplitViewVisibility = .all
    /// A phone's one column: the sidebar (the app's main menu) until
    /// something is opened.
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// A run the launch asked for (ISO_SHAKER_RUN_PROJECT), and whether
    /// it was started.
    @State private var launchRunStarted = false
    /// The launch's own selection, which opens no page on a phone.
    @State private var settingFirstSelection = false
    /// The menu commands' requests (New Project), and what they may ask.
    private let actions = ShakerActions.shared

    /// What a launch hook opens (ISO_SHAKER_OPEN_PROJECT,
    /// ISO_SHAKER_EDIT_PROJECT, ISO_SHAKER_RUN_PROJECT) is open from
    /// the first frame, on its page.
    public init() {
        let store = WebProjectStore()
        _store = State(initialValue: store)
        if let launched = Self.launchProject(store: store) {
            _selection = State(initialValue: launched)
            _compactColumn = State(initialValue: .detail)
            #if (os(iOS) || os(macOS)) && canImport(ShakerProjectLibrary)
            _savedProjectID = State(initialValue: launched)
            _showProjectFile = State(initialValue: true)
            if Self.launchHook("ISO_SHAKER_RUN_PROJECT", names: launched, store: store) {
                _pendingRun = State(initialValue: launched)
            }
            #endif
        }
    }

    #if (os(iOS) || os(macOS)) && canImport(ShakerProjectLibrary)
    // A launch request belongs to the first editor only. Reopening that file,
    // switching projects or resuming the view shouldn't restart the app.
    private func takeStartupRun(_ id: String) -> Bool {
        guard pendingRun == id, savedProjectID == id else { return false }
        pendingRun = nil
        return true
    }
    #endif

    private var compact: Bool { sizeClass == .compact }

    // Visor's shape: two columns, the sidebar (an inset grouped list of the
    // projects) and the project selected. A phone shows one at a time, the
    // sidebar first.
    public var body: some View {
        if store.migrationFailed {
            Text("Shaker could not copy your existing projects. The originals are safe. Check free space and file permissions, then restart Shaker.").padding()
        } else {
            #if os(WASI) && canImport(ShakerStudio)
            if showsStudio {
                StudioRoot(project: studioProject) { showsStudio = false }
            } else {
                workspace
            }
            #elseif os(Linux)
            if showSettings {
                ShakerSettings(hasProjects: hasProjects, nextRenderer: $nextRenderer, onDone: { showSettings = false })
            } else {
                workspace
            }
            #else
            workspace
            #endif
        }
    }

    private var ordinaryNavigation: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            sidebar
        } detail: {
            #if (os(iOS) || os(macOS)) && canImport(ShakerStudio)
            if selection == Self.sceneTag {
                StudioRoot(project: studioProject)
            } else {
                page
            }
            #else
            page
            #endif
        }
        .navigationSplitViewStyle(.balanced)
    }

    #if os(macOS) && canImport(ShakerProjectLibrary)
    private func show(_ tag: String) {
        if store.projects.contains(where: { $0.id == tag }) {
            openSavedEditor(tag)
            return
        }
        pendingRun = nil
        if tag == MacShelf.examples || tag == MacShelf.previousExamples { showExamples = true }
        if let id = savedProjectID { sessions[id]?.invalidate() }
        showProjectFile = false
        savedProjectID = nil
        selection = tag.isEmpty ? nil : tag
    }

    @ViewBuilder private var macNavigation: some View {
        let folder = shelf.url(for: selection, store: store)
        let saved = showProjectFile ? savedProjectID : nil
        if folder != nil || saved != nil {
            ProjectFileSheet(store: store, initialFolder: folder, savedProjectID: saved,
                             select: show, takeStartupRun: takeStartupRun,
                             embedded: .init(shelf: shelf, tag: selection ?? "",
                                 sidebar: { AnyView(macSidebar($0)) }))
                .id((selection ?? "") + "|" + (folder?.path ?? saved ?? "") + "|" + shelf.openID.uuidString)
        } else {
            ordinaryNavigation
        }
    }

    private var navigation: some View {
        macNavigation
            .onChange(of: actions.libraryRequests) { _, _ in
                switch actions.libraryRequest {
                case .restoreOrbit:
                    shelf.proceed {
                        store.restoreOrbit()
                        if store.orbit != nil { shelf.select(MacShelf.orbit, apply: show) }
                        else { shelf.error = store.orbitError ?? "Orbit is missing. Create a project from the Orbit template." }
                    }
                case .restoreExamples:
                    shelf.proceed {
                        store.restoreExamples()
                        if store.examples != nil { shelf.select(MacShelf.examples, apply: show) }
                        else { shelf.error = store.examplesError ?? "Examples is missing. Create a project from the Examples template." }
                    }
                case .revealBackups, .revealRecovery:
                    let directory = ShakerFiles.root.deletingLastPathComponent()
                        .appendingPathComponent("Shaker Backups", isDirectory: true)
                    let url = actions.libraryRequest == .revealRecovery
                        ? directory.appendingPathComponent("Before Autosave", isDirectory: true)
                        : (store.backup ?? directory)
                    if FileManager.default.fileExists(atPath: url.path) { shelf.reveal(url) }
                    else { shelf.error = "There are no recovery copies yet." }
                case .openFile: shelf.open(file: true, store: store, apply: show)
                case nil: break
                }
            }
            .onChange(of: actions.newPackageRequests) { _, _ in
                shelf.open(create: true, store: store, apply: show)
            }
            .alert("Shaker", isPresented: Binding(
                get: { shelf.error != nil }, set: { if !$0 { shelf.error = nil } }
            )) { Button("OK") { shelf.error = nil } } message: {
                Text(shelf.error ?? "")
            }
    }

    // An agent can edit the current draft while the picker is open. Ask
    // about the latest changes after dismissal, before creating anything.
    private func finishNewProject() {
        guard let requestedProject else { return }
        self.requestedProject = nil
        shelf.proceed {
            show(store.create(named: requestedProject.name, template: requestedProject.template).id)
        }
    }
    #elseif os(iOS) && canImport(ShakerProjectLibrary)
    private func openMobilePackage(_ url: URL) {
        pendingRun = nil
        savedProjectID = nil
        initialFolder = url
        showProjectFile = true
    }

    private func editMobileProject(_ id: String) {
        pendingRun = nil
        selection = id
        savedProjectID = id
        initialFolder = nil
        showProjectFile = true
    }

    private func closeMobileProject() {
        if let id = savedProjectID { sessions[id]?.invalidate() }
        pendingRun = nil
        returnedToProjects = true
        selection = nil
        compactColumn = .sidebar
        showProjectFile = false
        initialFolder = nil
        savedProjectID = nil
        mobileShelf.close()
    }

    @ViewBuilder private var navigation: some View {
        if showProjectFile {
            ProjectFileSheet(store: store, initialFolder: initialFolder, savedProjectID: savedProjectID,
                             select: { selection = $0 }, takeStartupRun: takeStartupRun,
                             mobileShelf: mobileShelf, backToProjects: closeMobileProject)
        } else {
            ordinaryNavigation
        }
    }

    private func matchesMobileProject(_ name: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || name.localizedStandardContains(query)
    }

    private var listedOrbit: URL? { matchesMobileProject("Orbit") ? store.orbit : nil }
    private var listedPreviousOrbit: URL? { matchesMobileProject("Orbit (Previous)") ? store.previousOrbit : nil }
    private var listedPreviousExamples: URL? { matchesMobileProject("Examples (Previous)") ? store.previousExamples : nil }

    @ViewBuilder private var mobileOrbit: some View {
        if let orbit = listedOrbit {
            Button { openMobilePackage(orbit) } label: { Label("Orbit", systemImage: "globe.americas") }
                .accessibilityIdentifier("open-orbit")
                .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .orbit) }
                .contextMenu { Button("Remove from Sidebar") { store.removeOrbit() } }
        }
        if let error = store.orbitError { Text(error).font(.footnote) }
    }

    @ViewBuilder private var previousPackages: some View {
        if let previous = listedPreviousOrbit {
            Button { openMobilePackage(previous) } label: { Label("Orbit (Previous)", systemImage: "clock.arrow.circlepath") }
        }
        if let previous = listedPreviousExamples {
            Button { openMobilePackage(previous) } label: { Label("Examples (Previous)", systemImage: "clock.arrow.circlepath") }
                .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .previousExamples) }
        }
    }

    @ViewBuilder private var linkedPackages: some View {
        ForEach(mobileShelf.projects.filter { matchesMobileProject($0.name) }) { project in
            Button { mobileShelf.reopen(project, select: openMobilePackage) } label: {
                Label(project.name, systemImage: "shippingbox")
            }
            .contextMenu { Button("Remove from Sidebar") { mobileShelf.remove(project) } }
        }
    }
    #else
    private var navigation: some View { ordinaryNavigation }
    #endif

    #if os(WASI)
    private var orbitStarter: WebProject? {
        store.projects.last { $0.folder?.isOrbitStarter == true }
    }

    private var canReviewOrbit: Bool {
        hasProjects && !reviewingOrbit && !openingOrbit && creationError == nil
    }

    private func reviewOrbitLink() {
        guard canReviewOrbit, let link = BrowserProjectHost.service?.takeOrbitLink(), !link.isEmpty else { return }
        orbitLink = link
        reviewingOrbit = true
    }

    private func openOrbit(link: String? = nil) {
        guard !openingOrbit else { return }
        openingOrbit = true
        Task { @MainActor in
            defer { openingOrbit = false }
            do {
                let copy: BrowserFolder
                if let link {
                    copy = try await BrowserProjectHost.copyOrbit(link: link)
                    try store.register(copy, named: "Orbit")
                } else {
                    copy = try await BrowserProjectHost.openOrbit(reusing: orbitStarter?.folder)
                    if copy.id != orbitStarter?.id { try store.register(copy, named: "Orbit (Example)") }
                }
                search = ""
                selection = copy.id
                if compact { compactColumn = .detail }
            } catch {
                creationError = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            }
        }
    }
    #endif

    private func makeProject() {
        #if os(macOS) && canImport(ShakerProjectLibrary)
        actions.newPackage()
        #elseif os(iOS) && canImport(ShakerProjectLibrary)
        mobileShelf.creating = true
        #else
        showNewProject = true
        #endif
    }

    private var newProjectSheet: some View {
        NewProjectSheet(templates: WebTemplate.all.map { ProjectTemplateChoice(id: $0.id, name: $0.name, subtitle: $0.subtitle, isBlank: $0.asset == nil) }) { name, choice in
            if let template = WebTemplate.all.first(where: { $0.id == choice.id }) {
                #if os(macOS) && canImport(ShakerProjectLibrary)
                requestedProject = (name, template)
                #elseif os(iOS) && canImport(ShakerProjectLibrary)
                editMobileProject(store.create(named: name, template: template).id)
                #elseif os(WASI)
                Task { @MainActor in
                    do {
                        let id = try await store.newBrowserProject(named: name, template: template)
                        search = ""
                        selection = id
                    } catch {
                        creationError = (error as? BrowserSelection.Failure)?.errorDescription
                            ?? BrowserSelection.Failure.storage.errorDescription
                    }
                }
                #else
                selection = store.create(named: name, template: template).id
                #endif
            }
        }
    }

    private var workspace: some View {
        navigation
        #if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
        .sheet(item: $history) { project in
            NavigationStack {
                TranscriptView(messages: store.loadChat(project.id).map(TranscriptMessage.init),
                               emptyBody: "This project has no saved conversations.")
                    .navigationTitle(project.name)
                    .inlineTitle()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { history = nil }
                        }
                    }
            }
            .windowSheetFrame(minWidth: 520, minHeight: 420)
        }
        #endif
        #if canImport(ShakerWorkspace) && !canImport(ShakerProjectLibrary)
        .sheet(isPresented: $showProjectFile) {
            ProjectFileSheet(store: store, initialFolder: initialFolder, savedProjectID: savedProjectID,
                             select: { selection = $0 })
        }
        #endif
        #if os(macOS) && canImport(ShakerProjectLibrary)
        .sheet(isPresented: $showNewProject, onDismiss: finishNewProject) { newProjectSheet }
        #else
        .sheet(isPresented: $showNewProject) { newProjectSheet }
        #endif
        .platformCommand("nextRenderer", nextRenderer ?? "")
        .platformCommand("projectRenderer", projectRenderer, on: .wasm)
        #if os(WASI)
        .overlay {
            if openingOrbit { ProgressView("Opening Orbit…") }
        }
        .onOpenURL { _ in reviewOrbitLink() }
        .onChange(of: canReviewOrbit) { ready in
            if ready { reviewOrbitLink() }
        }
        .alert("Open Orbit in Shaker?", isPresented: $reviewingOrbit) {
            Button("Create Copy") {
                openOrbit(link: orbitLink)
                orbitLink = ""
            }
            Button("Cancel", role: .cancel) { orbitLink = "" }
        } message: {
            Text("Create a project in this browser with the link’s Gravity.swift and inspector settings. Review the code before you run it.")
        }
        .alert("Couldn’t create the project", isPresented: Binding(
            get: { creationError != nil }, set: { if !$0 { creationError = nil } }
        )) { Button("OK") { creationError = nil } } message: {
            Text(creationError ?? "")
        }
        // A regular-width sheet can size itself to the short list of
        // panes. Keep the detail form and Done reachable at every width.
        .fullScreenCover(isPresented: $showSettings) {
            ShakerSettings(hasProjects: hasProjects, nextRenderer: $nextRenderer)
        }
        #elseif !os(Linux)
        .sheet(isPresented: $showSettings) {
            ShakerSettings(hasProjects: hasProjects, nextRenderer: $nextRenderer)
        }
        #endif
        .onAppear {
            #if canImport(ShakerMCP) && (os(Linux) || os(macOS))
            if ShakerHost.service?.supports("shell-metal") != true {
                DesktopAgentAccess.shared.restore()
            }
            #endif
            #if os(macOS) && canImport(ShakerProjectLibrary)
            shelf.start()
            #elseif os(iOS) && canImport(ShakerProjectLibrary)
            mobileShelf.start()
            #endif
            actions.canMakeProjects = hasProjects
            updateProjectCommands(selection)
            openFirstPageIfWide()
            #if os(WASI)
            reviewOrbitLink()
            #endif
            startLaunchRun()
        }
        .task { startLaunchRun() }
        // A window that widens past a phone's opens a page beside the sidebar.
        .onChange(of: sizeClass) { _ in openFirstPageIfWide() }
        // File › New Project (⌘N).
        .onChange(of: actions.newProjectRequests) { _ in
            #if os(iOS) && canImport(ShakerProjectLibrary)
            if hasProjects { mobileShelf.creating = true }
            #else
            if hasProjects { showNewProject = true }
            #endif
        }
        #if (os(macOS) || os(Linux)) && canImport(ShakerWorkspace) && canImport(ShakerMCP)
        .onChange(of: showNewProject) { showing in actions.creatingProject = showing }
        .onChange(of: actions.editSourceRequests) { _ in
            guard hasProjects && actions.canEditSource else { return }
            if !showProjectFile {
                initialFolder = nil
                savedProjectID = store.projects.first { $0.id == selection }?.id
                showProjectFile = true
            }
        }
        .onChange(of: showProjectFile) { showing in
            if !showing {
                if let id = savedProjectID { sessions[id]?.invalidate() }
                savedProjectID = nil
            }
        }
        #endif
        #if os(macOS) && canImport(ShakerWorkspace)
        .onChange(of: actions.openPackageRequests) { _ in
            #if canImport(ShakerProjectLibrary)
            if hasProjects { shelf.open(store: store, apply: show) }
            #else
            if hasProjects && !showProjectFile {
                savedProjectID = nil
                initialFolder = nil
                showProjectFile = true
            }
            #endif
        }
        #endif
        .onChange(of: selection) { value in
            updateProjectCommands(value)
            #if os(macOS) && canImport(ShakerProjectLibrary)
            if value != MacShelf.file { lastItem = value }
            #endif
            #if (os(iOS) || os(macOS)) && canImport(ShakerStudio)
            if let value { lastStudio = value == Self.sceneTag }
            #endif
            if let value, store.projects.contains(where: { $0.id == value }) { store.select(value) }
            if settingFirstSelection {
                settingFirstSelection = false
                return
            }
            if compact, compactColumn != (value == nil ? .sidebar : .detail) { compactColumn = value == nil ? .sidebar : .detail }
        }
    }

    private func updateProjectCommands(_ id: String?) {
        let open = store.projects.contains { $0.id == id }
        actions.projectOpen = open
        ShakerSurfaces.commandAvailability?(hasProjects, open)
    }

    /// Wide, the last project is open beside the sidebar; a phone stays on
    /// the sidebar, its main menu, with nothing selected (a selection there
    /// would open its page).
    private func openFirstPageIfWide() {
        guard !compact, selection == nil else { return }
        #if os(iOS) && canImport(ShakerProjectLibrary)
        guard !showProjectFile, !returnedToProjects else { return }
        #endif
        #if os(macOS) && canImport(ShakerProjectLibrary)
        if hasProjects, AppInfo.requestedTemplate.isEmpty {
            if let item = lastItem, item == "/studio" || shelf.url(for: item, store: store) != nil
                || store.projects.contains(where: { $0.id == item }) || shelf.projects.contains(where: { MacShelf.tag($0) == item }) {
                if store.projects.contains(where: { $0.id == item }) {
                    openSavedEditor(item)
                } else { shelf.select(item, apply: show) }
                if selection != nil { return }
            }
            if store.orbit != nil { selection = MacShelf.orbit; return }
        }
        #endif
        #if (os(iOS) || os(macOS)) && canImport(ShakerStudio)
        if (lastStudio ?? !store.hasIndex) && AppInfo.requestedTemplate.isEmpty {
            settingFirstSelection = true
            selection = Self.sceneTag
            return
        }
        #endif
        guard hasProjects, let last = store.selection ?? store.projects.first?.id else { return }
        settingFirstSelection = true
        #if os(macOS) && canImport(ShakerProjectLibrary)
        openSavedEditor(last)
        #elseif os(iOS) && canImport(ShakerProjectLibrary)
        editMobileProject(last)
        #else
        selection = last
        #endif
    }

    /// Headless hooks: ISO_SHAKER_OPEN_PROJECT=<id or name> opens a
    /// project; ISO_SHAKER_EDIT_PROJECT=<id or name> opens it with its
    /// code in the editor; ISO_SHAKER_RUN_PROJECT=<id or name> opens it
    /// and builds and runs it (the proof's shot of a canned example running).
    static func launchProject(store: WebProjectStore) -> String? {
        let environment = ProcessInfo.processInfo.environment
        for hook in ["ISO_SHAKER_RUN_PROJECT", "ISO_SHAKER_EDIT_PROJECT", "ISO_SHAKER_OPEN_PROJECT"] {
            if let key = environment[hook], !key.isEmpty,
               let project = store.projects.first(where: { $0.id == key || $0.name == key }) {
                return project.id
            }
        }
        return nil
    }

    /// ISO_SHAKER_AUTORUN=all compiles every project at launch.
    private func startLaunchRun() {
        guard !launchRunStarted else { return }
        launchRunStarted = true
        if ProcessInfo.processInfo.environment["ISO_SHAKER_AUTORUN"] == "all" {
            compileEveryProject()
        }
    }

    /// ISO_SHAKER_AUTORUN=all: every project compiled with the host's
    /// compiler, each logged ("[shaker] compiled <name>" or "compile
    /// failed <name>: <diagnostics>"), then "[shaker] compiled all": what
    /// the e2e reads ("every project compiles").
    private func compileEveryProject() {
        #if os(WASI)
        let projects = store.projects.filter { $0.folder == nil }.map { ($0.name, store.source($0.id)) }
        #else
        let projects = store.projects.map { ($0.name, store.source($0.id)) }
        #endif
        Task { @MainActor in
            for (name, source) in projects {
                do {
                    #if os(WASI)
                    let source = try ProjectPreview.application(source)
                    #endif
                    let diagnostics = try await ProjectBuilds.shared.check(source: source)
                    shakerLog(diagnostics.isEmpty ? "[shaker] compiled \(name): \(source.utf8.count) bytes of source"
                                  : "[shaker] compile failed \(name): \(diagnostics.prefix(300))")
                } catch {
                    shakerLog("[shaker] compile failed \(name): \(error)")
                }
            }
            shakerLog("[shaker] compiled all")
        }
    }

    // MARK: Sidebar

    // Apple's system search field follows the sidebar on iPad and Mac.
    // Other hosts use NavigationUI's search and compact compose bar.
    @ViewBuilder private var searchableProjects: some View {
        #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
        projectList.searchable(text: $search, placement: .sidebar, prompt: "Search projects")
        #elseif os(WASI)
        ListSearchChrome(text: $search, prompt: "Search projects") { projectList }
        #else
        let compose: (() -> Void)? = hasProjects && compact ? { showNewProject = true } : nil
        ListSearchChrome(text: $search, prompt: "Search projects", composeLabel: "New Project",
                         compose: compose) { projectList }
        #endif
    }

    #if os(macOS) && canImport(ShakerProjectLibrary)
    private var sidebar: some View { macSidebar(nil) }

    private func openSavedEditor(_ id: String) {
        pendingRun = nil
        if let old = savedProjectID { sessions[old]?.invalidate() }
        selection = id
        initialFolder = nil
        savedProjectID = id
        showProjectFile = true
    }

    private func macSidebar(_ outline: MacPackageOutline?) -> some View {
        MacProjectList(store: store, shelf: shelf, selection: $selection, showExamples: $showExamples, search: $search,
                       studio: offersScenes, outline: outline, savedFile: savedProjectID, show: show,
                       editSaved: openSavedEditor, history: { history = $0 }, forget: { project in
            if shelf.confirmDeletion(project, selected: project.id == selection) {
                delete(project: project.id)
            }
        })
        .searchable(text: $search, placement: .sidebar, prompt: "Projects and files")
        .navigationTitle("")
        .navigationSplitViewColumnWidth(min: 205, ideal: 266, max: 395)
    }
    #else
    private var sidebar: some View {
        searchableProjects
        .navigationTitle("Shaker")
        .toolbar {
            if PlatformTraits.settingsInToolbar {
                ToolbarItem(placement: .navigation) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("settings")
                        .help("Settings")
                }
            }
            #if os(iOS) && canImport(ShakerProjectLibrary)
            if hasProjects {
                ToolbarItem(placement: .primaryAction) {
                    MobileProjectMenu(shelf: mobileShelf, store: store, select: openMobilePackage)
                }
            }
            #else
            #if os(WASI)
            if hasProjects {
                ToolbarItem(placement: .primaryAction) {
                    BrowserProjectMenu(create: { showNewProject = true },
                                       reopenOrbit: orbitStarter == nil ? nil : { openOrbit() }) { folder, name in
                        try store.register(folder, named: name)
                        search = ""
                        selection = folder.id
                    }
                }
            }
            #else
            if hasProjects && (!compact || PlatformTraits.systemSearch) {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNewProject = true } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New Project")
                        .accessibilityIdentifier("new-project")
                        .help("New Project")
                }
            }
            #endif
            #if canImport(ShakerWorkspace)
            if hasProjects {
                ToolbarItem(placement: .primaryAction) {
                    Button { savedProjectID = nil; initialFolder = nil; showProjectFile = true } label: { Image(systemName: "folder") }
                        .accessibilityLabel("Open Swift File or Folder")
                        .accessibilityIdentifier("open-project-file")
                        .help("Open Swift File or Folder")
                }
            }
            #endif
            #endif
        }
        .navigationSplitViewColumnWidth(min: 240, ideal: 360, max: 480)
    }
    #endif

    /// The projects, those the search names.
    private var projectList: some View {
        List(selection: $selection) {
            #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
            if DesktopAgentAccess.shared.enabled {
                Button("MCP On · Disconnect") { DesktopAgentAccess.shared.disconnect() }
                    .accessibilityIdentifier("mcp-stop")
                    .help("Turn off agent access in Shaker")
            }
            #endif
            if hasProjects {
                Section("Projects") {
                    #if os(iOS) && canImport(ShakerProjectLibrary)
                    mobileOrbit
                    #endif
                    #if canImport(ShakerWorkspace)
                    if let examples = listedExamples {
                        Button {
                            savedProjectID = nil
                            initialFolder = examples
                            showProjectFile = true
                        } label: {
                            Label("Examples", systemImage: "folder")
                        }
                        .accessibilityIdentifier("open-examples")
                        #if os(iOS)
                        .onAppear { ProjectLaunchProbe.current?.appeared(store, row: .examples) }
                        #endif
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) { deletingExamples = true }
                        }
                        .contextMenu {
                            Button("Delete", role: .destructive) { deletingExamples = true }
                        }
                        .confirmationDialog("Delete Examples?", isPresented: $deletingExamples,
                                            titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { store.deleteExamples() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This deletes the entire Examples package, including your edits and any files you added. This can't be undone.")
                        }
                    }
                    if let error = store.examplesError {
                        Text("Examples: " + error).font(.footnote)
                    }
                    #endif
                    #if os(iOS) && canImport(ShakerProjectLibrary)
                    previousPackages
                    #endif
                    #if canImport(ShakerStudio)
                    if matchesStudio { studioEntry }
                    #endif
                    #if os(iOS) && canImport(ShakerProjectLibrary)
                    linkedPackages
                    #endif
                    #if os(WASI)
                    if matchesExamples {
                        Button { openOrbit() } label: { Label("Open Orbit", systemImage: "globe.americas") }
                            .accessibilityLabel("Open Orbit")
                            .accessibilityIdentifier("open-orbit")
                            .disabled(openingOrbit)
                    }
                    ForEach(searchedProjects) { project in
                        if let folder = project.folder {
                            BrowserFolderRow(folder: folder, name: project.name, selected: selection == project.id,
                                show: {
                                    selection = project.id
                                    if compact { compactColumn = .detail }
                                }, delete: { deleting = project })
                        }
                    }
                    #endif
                    ForEach(searchedApps) { project in
                        savedProjectRow(project)
                            // Delete as Visor's and Shireworks' rows have it:
                            // a swipe (never a full one) and the context
                            // menu, each confirmed: a project's code and chat
                            // go with it, and a right-click is easily missed.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { deleting = project } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .accessibilityLabel("Delete \(project.name)")
                            }
                            .contextMenu {
                                #if os(iOS) && canImport(ShakerProjectLibrary)
                                Button("Show Project History") { history = project }
                                #endif
                                Button(role: .destructive) { deleting = project } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .accessibilityLabel("Delete \(project.name)")
                            }
                    }
                }
            }
            #if canImport(ShakerStudio)
            if !hasProjects && matchesStudio { studioEntry }
            #endif
        }
        .confirmationDialog("Delete Project?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { project in
            Button("Delete", role: .destructive) { delete(project: project.id) }
            Button("Cancel", role: .cancel) {}
        } message: { project in
            Text("“\(project.name)”, its code and its chat are deleted. This can't be undone.")
        }
        .overlay(alignment: .center) {
            if hasProjects, store.projects.isEmpty, !offersScenes, !matchesExamples {
                ContentUnavailableView {
                    Label("No Projects", systemImage: "folder")
                } description: {
                    Text("Start with a template or open your Swift source.")
                } actions: {
                    Button("New Project", action: makeProject)
                        .accessibilityIdentifier("empty-new-project")
                }
            } else if hasProjects, searchedProjects.isEmpty, !search.isEmpty, !matchesExamples, !matchesStudio {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text("No project's name has “\(search.trimmingCharacters(in: .whitespaces))” in it.")
                }
            }
        }
        .projectListStyle()
        #if os(iOS) && canImport(ShakerWorkspace)
        .onAppear { ProjectLaunchProbe.current?.appeared(store) }
        #endif
    }

    #if canImport(ShakerStudio)
    private var studioEntry: some View {
        #if os(iOS) || os(macOS)
        Label("3D Studio", systemImage: "cube.transparent")
            .accessibilityIdentifier("open-studio")
            .tag(Self.sceneTag)
        #else
        Button { showsStudio = true } label: {
            Label("3D Studio", systemImage: "square.stack.3d.up")
        }.accessibilityIdentifier("open-studio")
        #endif
    }
    #endif

    private var matchesStudio: Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return offersScenes && (query.isEmpty || "3D Studio".localizedCaseInsensitiveContains(query))
    }

    private var offersScenes: Bool {
        #if canImport(ShakerStudio)
        true
        #else
        false
        #endif
    }

    @ViewBuilder private func savedProjectRow(_ project: WebProject) -> some View {
        #if os(iOS) && canImport(ShakerProjectLibrary)
        Button { editMobileProject(project.id) } label: {
            Label(project.name, systemImage: "swift")
        }
        #else
        Label(project.name, systemImage: "folder").tag(project.id)
        #endif
    }

    #if canImport(ShakerWorkspace)
    private var listedExamples: URL? {
        #if os(iOS) && canImport(ShakerProjectLibrary)
        matchesMobileProject("Examples") ? store.examples : nil
        #else
        search.isEmpty || "Examples".localizedCaseInsensitiveContains(search) ? store.examples : nil
        #endif
    }
    #endif

    private var matchesExamples: Bool {
        #if os(iOS) && canImport(ShakerProjectLibrary)
        return listedOrbit != nil || listedPreviousOrbit != nil || listedExamples != nil || listedPreviousExamples != nil
            || mobileShelf.projects.contains { matchesMobileProject($0.name) }
        #elseif os(WASI)
        let query = search.trimmingCharacters(in: .whitespaces)
        return orbitStarter == nil && BrowserProjectHost.service?.hasOrbit() == true
            && (query.isEmpty || "Open Orbit".localizedCaseInsensitiveContains(query))
        #elseif canImport(ShakerWorkspace)
        let query = search.trimmingCharacters(in: .whitespaces)
        return store.examples != nil && (query.isEmpty || "Examples (Previous)".localizedCaseInsensitiveContains(query))
        #else
        false
        #endif
    }

    private var searchedProjects: [WebProject] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.projects }
        return store.projects.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var searchedApps: [WebProject] {
        #if os(WASI)
        searchedProjects.filter { $0.folder == nil }
        #else
        searchedProjects
        #endif
    }

    private func delete(project id: String) {
        store.delete(id)
        sessions[id] = nil
        if selection == id {
            #if os(macOS) && canImport(ShakerProjectLibrary)
            show(store.selection ?? "")
            #elseif os(iOS) && canImport(ShakerProjectLibrary)
            closeMobileProject()
            #else
            selection = compact ? nil : store.selection
            #endif
        }
    }

    // MARK: The page

    @ViewBuilder
    private var page: some View {
        #if os(WASI)
        if let project = store.projects.first(where: { $0.id == selection }), let folder = project.folder {
            BrowserFolderPage(folder: folder, active: { selection == folder.id }, reveal: {
                search = ""
                columns = .all
                folder.reveal = UUID()
            })
            .id(folder.id)
        } else {
            singleFilePage
        }
        #else
        singleFilePage
        #endif
    }

    @ViewBuilder
    private var singleFilePage: some View {
        if let id = selection, let session = session(for: id) {
            Barred {
                ProjectView(session: session,
                            runAtLaunch: Self.launchHook("ISO_SHAKER_RUN_PROJECT", names: id, store: store),
                            editAtLaunch: Self.launchHook("ISO_SHAKER_EDIT_PROJECT", names: id, store: store))
                    .id(id)
                    .navigationTitle(store.projects.first(where: { $0.id == id })?.name ?? "Project")
                    .inlineTitle()
            }
        } else if hasProjects {
            Barred {
                ContentUnavailableView {
                    Label("No Project Open", systemImage: "folder")
                } description: {
                    Text("Pick a project in the sidebar, or make a new one.")
                } actions: {
                    Button("New Project", action: makeProject)
                        .accessibilityIdentifier("placeholder-new-project")
                }
            }
        } else {
            Barred {
                ContentUnavailableView {
                    Label("No Compiler Here", systemImage: "hammer")
                } description: {
                    Text("Shaker can't build a project on this platform yet.")
                }
            }
        }
    }

    /// Whether the launch hook `hook` names this project.
    static func launchHook(_ hook: String, names id: String, store: WebProjectStore) -> Bool {
        guard let key = ProcessInfo.processInfo.environment[hook], !key.isEmpty else { return false }
        return store.projects.first(where: { $0.id == key || $0.name == key })?.id == id
    }

    private func session(for id: String) -> ProjectSession? {
        guard store.projects.contains(where: { $0.id == id }) else { return nil }
        if let existing = sessions[id] { return existing }
        let session = ProjectSession(projectID: id, store: store)
        Task { @MainActor in sessions[id] = session }
        return session
    }
}

/// A column with nothing selected.
struct Placeholder: View {
    let text: String

    var body: some View {
        VStack {
            Spacer()
            Text(text).font(.headline).foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A saved app with its Swift source and any transcript from an older version.
struct ProjectView: View {
    var session: ProjectSession
    /// Build and run as soon as the page appears (ISO_SHAKER_RUN_PROJECT).
    var runAtLaunch = false
    /// Its code in the editor as soon as the page appears
    /// (ISO_SHAKER_EDIT_PROJECT: the proof's shot of the editor).
    var editAtLaunch = false
    @State private var showHistory = false
    @State private var ranAtLaunch = false
    @State private var editedAtLaunch = false
    #if os(WASI)
    @State private var previewTitle: String?
    @State private var retryPreview: Int?

    private func stopPreview() {
        guard previewTitle != nil else { return }
        previewTitle = nil
        ShakerHost.service?.stop()
    }
    #endif
    @State private var request: UUID?
    private var compiling: Bool { request != nil }
    @State private var showEditor = false
    #if canImport(ShakerSourceLinks)
    @State private var showSourceLink = false
    #endif
    @State private var running = false
    @State private var buildFailure: String?
    /// The page the host serves the build at, while the web-run sheet is up.
    @State private var webRun: URL?

    #if os(macOS) && canImport(ShakerMCP)
    private var presentingProject: Bool {
        #if canImport(ShakerSourceLinks)
        if showSourceLink { return true }
        #endif
        return showEditor || compiling || running || webRun != nil || buildFailure != nil
    }
    #endif

    private func editSource() {
        #if os(WASI)
        stopPreview()
        #endif
        #if (os(macOS) || os(Linux)) && canImport(ShakerWorkspace) && canImport(ShakerMCP)
        ShakerActions.shared.editSource()
        #else
        showEditor = true
        #endif
    }

    private var savedSource: some View {
        ScrollView {
            Text(verbatim: session.source)
                .font(.system(size: 14, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.gray.opacity(0.08)).cornerRadius(10)
    }

    private var projectContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("App.swift").font(.headline)
                Spacer()
                #if os(WASI)
                if !showHistory, session.source.contains("#Preview") {
                    BrowserPreviewButton(source: session.source, showing: previewTitle != nil,
                                         choose: { run(preview: $0) }, stop: stopPreview, fail: { buildFailure = $0 })
                }
                #endif
                if !session.messages.isEmpty {
                    Button(showHistory ? "Source" : "History") { showHistory.toggle() }
                        .accessibilityIdentifier("project-history")
                }
            }
            if showHistory {
                TranscriptView(messages: session.messages.map(TranscriptMessage.init), emptyBody: "")
            } else {
                #if os(WASI)
                BrowserPreviewLayout(title: $previewTitle, content: savedSource)
                #else
                savedSource
                #endif
            }
            HStack {
                Button("Edit source") { editSource() }
                Spacer()
                Button("Run project") { run() }.buttonStyle(.borderedProminent)
            }
            if ShakerHost.service?.supports("local-preview") == true {
                Text("Local preview • Use sample data only. Network access is disabled.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .padding()
    }

    var body: some View {
        projectContent
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { editSource() } label: { Image(systemName: "pencil") }
                    .accessibilityLabel("Edit")
                    .accessibilityIdentifier("edit")
                    .help("Edit App.swift")
                #if canImport(ShakerSourceLinks)
                if SourceLinkSheet.player != nil {
                    Button { showSourceLink = true } label: {
                        #if os(Linux)
                        Text("Share")
                        #else
                        Image(systemName: "square.and.arrow.up")
                        #endif
                    }
                    .accessibilityLabel("Share Swift")
                    .accessibilityIdentifier("share-swift")
                    .help("Share the saved Swift as a link")
                }
                #endif
                if ShakerHost.service?.supports("web-run") == true {
                    Button { run(onWeb: true) } label: { Image(systemName: "globe") }
                        .accessibilityLabel("Run on the web")
                        .accessibilityIdentifier("run-web")
                        .help("Run on the web")
                }
                Button { run() } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel("Run")
                    .accessibilityIdentifier("run")
                    .help("Run")
            }
        }
        .disabled(compiling)
        .overlay(alignment: .center) {
            if compiling {
                HStack(spacing: 10) { ProgressView(); Text("Building…") }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.gray.opacity(0.2)))
            }
        }
        #if canImport(ShakerSourceLinks)
        .sheet(isPresented: $showSourceLink) {
            let id = session.projectID
            let name = session.store.projects.first { $0.id == id }?.name ?? "Main"
            SourceLinkSheet(projectName: name, fileName: "App.swift") {
                try? ProjectCopies.savedSource(id: id, in: ShakerFiles.root)
            }
        }
        #endif
        .sheet(isPresented: $showEditor) {
            ProjectEditorSheet(
                fileName: "App.swift",
                load: { session.store.source(session.projectID) },
                save: { text in
                    session.store.write(session.projectID, source: text)
                    session.invalidate()
                }
            ) { text in
                CodeEditorView(text: text, fileName: "App.swift")
            }
        }
        #if os(WASI)
        .browserBuildError($buildFailure) { run(preview: retryPreview) }
        .onChange(of: showHistory) { _ in stopPreview() }
        .onDisappear { stopPreview() }
        #else
        .sheet(isPresented: Binding(get: { buildFailure != nil }, set: { if !$0 { buildFailure = nil } })) {
            BuildDiagnosticsSheet(diagnostics: buildFailure ?? "")
        }
        #endif
        .sheet(isPresented: Binding(get: { webRun != nil }, set: { if !$0 { webRun = nil } })) {
            WebRunSheet(url: webRun, title: session.store.projects.first(where: { $0.id == session.projectID })?.name ?? "Project")
        }
        .runCover(isPresented: $running)
        #if os(macOS) && canImport(ShakerMCP)
        .onChange(of: presentingProject, initial: true) { _, showing in
            ShakerActions.shared.projectSheetOpen = showing
        }
        .onDisappear { ShakerActions.shared.projectSheetOpen = false }
        #endif
        .onDisappear { request = nil }
        // Project › Run (⌘R): this project, the one open.
        .onChange(of: ShakerActions.shared.runRequests) { _ in
            guard !compiling, !running else { return }
            run()
        }
        .onAppear {
            if editAtLaunch, !editedAtLaunch {
                editedAtLaunch = true
                showEditor = true
            }
            guard runAtLaunch, !ranAtLaunch else { return }
            ranAtLaunch = true
            run()
        }
    }

    /// Build (when the last build is stale), then run full screen — or, on
    /// a host that serves it as a page, in the web-run sheet.
    private func run(onWeb: Bool = false, preview: Int? = nil) {
        guard !compiling else { return }
        #if os(WASI)
        stopPreview()
        retryPreview = preview
        #endif
        let id = UUID()
        let source = session.store.source(session.projectID)
        request = id
        Task { @MainActor in
            defer { if request == id { request = nil } }
            do {
                #if os(WASI)
                let program = try BrowserSavedProgram(project: session.projectID, source: source, preview: preview)
                let (owner, input) = (program.project, program.source)
                #else
                let (owner, input) = (session.projectID, source)
                #endif
                let url = try await ProjectBuilds.shared.run(project: owner, source: input, onWeb: onWeb, standalone: preview == nil) {
                    request == id && session.store.source(session.projectID).utf8.elementsEqual(source.utf8)
                }
                guard request == id else { return }
                #if os(WASI)
                if let name = program.previewName {
                    previewTitle = name
                    return
                }
                #endif
                if let url {
                    if let present = ShakerSurfaces.presentWeb {
                        present(url, session.store.projects.first(where: { $0.id == session.projectID })?.name ?? "Project")
                    } else {
                        webRun = url
                    }
                } else if let present = ShakerSurfaces.presentRun {
                    present()
                } else {
                    running = true
                }
            } catch {
                if request == id { buildFailure = String(describing: error) }
            }
        }
    }
}

/// The platform's code editor: the host's where it has one (the Apple apps'
/// highlighted UITextView or NSTextView, apple/host/CodeEditor.swift), the
/// web page's and Android's highlighted one, else a TextEditor.
struct CodeEditorView: View {
    @Binding var text: String
    let fileName: String

    var body: some View {
        if let editor = ShakerSurfaces.codeEditor {
            editor($text, fileName)
        } else {
            BuiltInCodeEditor(text: $text, fileName: fileName)
        }
    }
}

extension View {
    /// The running build full screen, with a shake (or Esc) to leave: the
    /// host's run surface. The host started the run; the cover comes down
    /// when the run stops or the reader leaves.
    func runCover(isPresented: Binding<Bool>, title: String = "Running App") -> some View {
        let leave = {
            ShakerHost.service?.stop()
            isPresented.wrappedValue = false
        }
        return modifier(HostWhileRunning(running: isPresented.wrappedValue)).fullScreenCoverOrSheet(isPresented: isPresented) {
            #if os(WASI)
            BrowserRun(title: title, leave: leave, stopped: { isPresented.wrappedValue = false })
            #else
            ShakeToLeave(message: "Shake your phone — or press Esc — any time to get back here.", onLeave: leave) {
                RunSurfaceView(onStopped: { isPresented.wrappedValue = false })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .stopButtonWhereNoShake(action: leave)
            #endif
        }
    }
}

/// The host's view of the running build.
struct RunSurfaceView: View {
    let onStopped: () -> Void

    var body: some View {
        if let surface = ShakerSurfaces.run {
            surface(onStopped)
        } else {
            BuiltInRunSurface(onStopped: onStopped)
        }
    }
}

extension TranscriptMessage {
    init(_ message: ChatMessage) {
        let role: TranscriptMessage.Role
        switch message.role {
        case .user: role = .user
        case .assistant: role = .assistant
        case .tool: role = .tool
        }
        self.init(
            id: message.id, role: role, text: message.text,
            activities: message.activities,
            toolName: message.toolName)
    }
}
