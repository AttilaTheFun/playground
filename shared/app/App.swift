// Shaker: one shell on every platform, written in SwiftUI and
// compiled against Apple's SwiftUI (iOS, macOS) and Isomer's (the web,
// Android, Linux, Windows). Its sidebar is the projects: describe an app,
// an agent writes the SwiftUI, and the app compiles it to a wasm reactor
// on the device and runs it. New projects start from the canned examples
// (the templates: Counter, 2048, the Pokédex…), which live only here.
// What is platform-bound (the compiler, running a reactor, the chat's
// network, the code editor) is the host's: ShakerHostService
// (Services.swift), and the views a host injects (ShakerSurfaces).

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
    @State private var sessions: [String: WebAgentSession] = [:]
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
    @State private var showNewProject = false
    #if canImport(ShakerWorkspace)
    @State private var showProjectFile = false
    @State private var initialFolder: URL?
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
        }
    }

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
            #else
            workspace
            #endif
        }
    }

    private var workspace: some View {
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
        #if canImport(ShakerWorkspace)
        .sheet(isPresented: $showProjectFile) {
            ProjectFileSheet(store: store, initialFolder: initialFolder, select: { selection = $0 }) {
                // The host shares its last build between projects.
                for session in sessions.values { session.buildOK = false }
            }
        }
        #endif
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet(templates: WebTemplate.all.map { ProjectTemplateChoice(id: $0.id, name: $0.name, subtitle: $0.subtitle, isBlank: $0.asset == nil) }) { name, choice in
                if let template = WebTemplate.all.first(where: { $0.id == choice.id }) {
                    let project = store.create(named: name, template: template)
                    selection = project.id
                }
            }
        }
        .platformCommand("nextRenderer", nextRenderer ?? "")
        .platformCommand("projectRenderer", projectRenderer, on: .wasm)
        .sheet(isPresented: $showSettings) {
            ShakerSettings(hasProjects: hasProjects, nextRenderer: $nextRenderer)
        }
        .onAppear {
            actions.canMakeProjects = hasProjects
            updateProjectCommands(selection)
            openFirstPageIfWide()
            startLaunchRun()
        }
        .task { startLaunchRun() }
        // A window that widens past a phone's opens a page beside the sidebar.
        .onChange(of: sizeClass) { _ in openFirstPageIfWide() }
        // File › New Project (⌘N).
        .onChange(of: actions.newProjectRequests) { _ in
            if hasProjects { showNewProject = true }
        }
        #if os(macOS) && canImport(ShakerWorkspace)
        .onChange(of: actions.openPackageRequests) { _ in
            if hasProjects && !showProjectFile {
                initialFolder = nil
                showProjectFile = true
            }
        }
        #endif
        .onChange(of: selection) { value in
            updateProjectCommands(value)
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
        #if (os(iOS) || os(macOS)) && canImport(ShakerStudio)
        if (lastStudio ?? !store.hasIndex) && AppInfo.requestedTemplate.isEmpty {
            settingFirstSelection = true
            selection = Self.sceneTag
            return
        }
        #endif
        guard hasProjects, let last = store.selection ?? store.projects.first?.id else { return }
        settingFirstSelection = true
        selection = last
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
        let projects = store.projects.map { ($0.name, store.source($0.id)) }
        Task { @MainActor in
            for (name, source) in projects {
                do {
                    let diagnostics = try await ShakerHost.service?.compile(source: source) ?? "no host"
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
        #else
        let compose: (() -> Void)? = hasProjects && compact ? { showNewProject = true } : nil
        ListSearchChrome(text: $search, prompt: "Search projects", composeLabel: "New Project",
                         compose: compose) { projectList }
        #endif
    }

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
            if hasProjects && (!compact || PlatformTraits.systemSearch) {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNewProject = true } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New Project")
                        .accessibilityIdentifier("new-project")
                        .help("New Project")
                }
            }
            #if canImport(ShakerWorkspace)
            if hasProjects {
                ToolbarItem(placement: .primaryAction) {
                    Button { initialFolder = nil; showProjectFile = true } label: { Image(systemName: "folder") }
                        .accessibilityLabel("Open Swift File or Folder")
                        .accessibilityIdentifier("open-project-file")
                        .help("Open Swift File or Folder")
                }
            }
            #endif
        }
        .navigationSplitViewColumnWidth(min: 240, ideal: 360, max: 480)
    }

    /// The projects, those the search names.
    private var projectList: some View {
        List(selection: $selection) {
            #if canImport(ShakerStudio)
            #if os(iOS) || os(macOS)
            if search.isEmpty {
                Section("Scenes") {
                    Label("3D Studio", systemImage: "cube.transparent")
                        .accessibilityIdentifier("open-studio")
                        .tag(Self.sceneTag)
                }
            }
            #else
            if search.isEmpty {
                Section("Scenes") {
                    Button { showsStudio = true } label: {
                        Label("3D Studio", systemImage: "square.stack.3d.up")
                    }.accessibilityIdentifier("open-studio")
                }
            }
            #endif
            #endif
            if hasProjects {
                Section("Projects") {
                    #if canImport(ShakerWorkspace)
                    if let examples = store.examples, matchesExamples {
                        Button {
                            initialFolder = examples
                            showProjectFile = true
                        } label: {
                            Label("Examples", systemImage: "folder")
                        }
                        .accessibilityIdentifier("open-examples")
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
                    ForEach(searchedProjects) { project in
                        Label(project.name, systemImage: "folder")
                            .tag(project.id)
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
                                Button(role: .destructive) { deleting = project } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .accessibilityLabel("Delete \(project.name)")
                            }
                    }
                }
            }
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
                    Text("Make one from a template, or describe an app and let the agent write it.")
                } actions: {
                    Button("New Project") { showNewProject = true }
                        .accessibilityIdentifier("empty-new-project")
                }
            } else if hasProjects, searchedProjects.isEmpty, !search.isEmpty, !matchesExamples {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text("No project's name has “\(search.trimmingCharacters(in: .whitespaces))” in it.")
                }
            }
        }
        .projectListStyle()
    }

    private var offersScenes: Bool {
        #if canImport(ShakerStudio)
        true
        #else
        false
        #endif
    }

    private var matchesExamples: Bool {
        #if canImport(ShakerWorkspace)
        let query = search.trimmingCharacters(in: .whitespaces)
        return store.examples != nil && (query.isEmpty || "Examples".localizedCaseInsensitiveContains(query))
        #else
        false
        #endif
    }

    private var searchedProjects: [WebProject] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.projects }
        return store.projects.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func delete(project id: String) {
        store.delete(id)
        sessions[id] = nil
        if selection == id { selection = compact ? nil : store.selection }
    }

    // MARK: The page

    @ViewBuilder
    private var page: some View {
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
                    Button("New Project") { showNewProject = true }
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

    private func session(for id: String) -> WebAgentSession? {
        guard store.projects.contains(where: { $0.id == id }) else { return nil }
        if let existing = sessions[id] { return existing }
        let session = WebAgentSession(projectID: id, store: store)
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

/// One project: AgentUI's AgentView (the transcript over the composer), with
/// Edit and Run as bar items that open modals (the editor sheet, the
/// full-screen run).
struct ProjectView: View {
    var session: WebAgentSession
    /// Build and run as soon as the page appears (ISO_SHAKER_RUN_PROJECT).
    var runAtLaunch = false
    /// Its code in the editor as soon as the page appears
    /// (ISO_SHAKER_EDIT_PROJECT: the proof's shot of the editor).
    var editAtLaunch = false
    @State private var draft = ""
    @State private var ranAtLaunch = false
    @State private var editedAtLaunch = false
    @State private var compiling = false
    @State private var showEditor = false
    #if canImport(ShakerSourceLinks)
    @State private var showSourceLink = false
    #endif
    @State private var running = false
    @State private var buildFailure: String?
    /// The page the host serves the build at, while the web-run sheet is up.
    @State private var webRun: URL?

    private var agent: some View {
        AgentView(
            messages: session.messages.map(TranscriptMessage.init),
            activity: session.activity,
            error: session.error,
            emptyBody: "Describe a screen or an app. The agent writes the SwiftUI, compiles it here, fixes errors, and runs it.",
            emptyFootnote: "Model: \(WebSettings.model)",
            draft: $draft,
            placeholder: "Describe the app…",
            busy: session.busy,
            send: send,
            stop: { session.cancel() })
    }

    private var projectContent: some View {
        #if canImport(ShakerStudio)
        Group {
            if ShakerHost.service?.supports("local-preview") == true {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("App.swift").font(.headline)
                        Spacer()
                        Button("Edit source") { showEditor = true }
                        Button("Run project") { run() }.buttonStyle(.borderedProminent)
                    }
                    ScrollView {
                        Text(session.store.source(session.projectID))
                            .font(.system(size: 14, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.opacity(0.08)).cornerRadius(10)
                    Text("Local preview • Use sample data only. Network access and agent chat are disabled.")
                        .font(.footnote).foregroundColor(.secondary)
                }.padding(20)
            } else {
                agent
            }
        }
        #else
        agent
        #endif
    }

    var body: some View {
        projectContent
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showEditor = true } label: { Image(systemName: "pencil") }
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
                    .disabled(session.busy)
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
                    session.buildOK = false
                    session.fileVersion += 1
                }
            ) { text in
                CodeEditorView(text: text, fileName: "App.swift")
            }
        }
        .sheet(isPresented: Binding(get: { buildFailure != nil }, set: { if !$0 { buildFailure = nil } })) {
            BuildDiagnosticsSheet(diagnostics: buildFailure ?? "")
        }
        .sheet(isPresented: Binding(get: { webRun != nil }, set: { if !$0 { webRun = nil } })) {
            WebRunSheet(url: webRun, title: session.store.projects.first(where: { $0.id == session.projectID })?.name ?? "Project")
        }
        .runCover(isPresented: $running)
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

    private func send() {
        let text = draft
        draft = ""
        session.send(text)
    }

    /// Build (when the last build is stale), then run full screen — or, on
    /// a host that serves it as a page, in the web-run sheet.
    private func run(onWeb: Bool = false) {
        Task { @MainActor in
            if !session.buildOK {
                compiling = true
                let result = await session.build()
                compiling = false
                guard result == "ok" else {
                    buildFailure = session.lastDiagnostics ?? result
                    return
                }
            }
            do {
                if onWeb {
                    guard let host = ShakerHost.service else { return }
                    let url = try host.publishWebRun()
                    if let present = ShakerSurfaces.presentWeb {
                        present(url, session.store.projects.first(where: { $0.id == session.projectID })?.name ?? "Project")
                    } else {
                        webRun = url
                    }
                } else {
                    _ = try await ShakerHost.service?.run(project: session.projectID)
                    if let present = ShakerSurfaces.presentRun {
                        present()
                    } else {
                        running = true
                    }
                }
            } catch {
                session.error = "\(error)"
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
    func runCover(isPresented: Binding<Bool>) -> some View {
        let leave = {
            ShakerHost.service?.stop()
            isPresented.wrappedValue = false
        }
        return modifier(HostWhileRunning(running: isPresented.wrappedValue)).fullScreenCoverOrSheet(isPresented: isPresented) {
            ShakeToLeave(message: "Shake your phone — or press Esc — any time to get back here.", onLeave: leave) {
                RunSurfaceView(onStopped: { isPresented.wrappedValue = false })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .stopButtonWhereNoShake(action: leave)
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
            activities: message.toolCalls.map { WebAgentSession.activityLabel($0).withoutEllipsis },
            toolName: message.toolName)
    }
}

/// Settings: a sheet from the sidebar's gear, or the Mac's Settings window
/// (⌘,), which has no Done.
public struct ShakerSettings: View {
    let hasProjects: Bool
    private var showsAgentSettings: Bool {
        #if canImport(ShakerStudio)
        hasProjects && ShakerHost.service?.supports("local-preview") != true
        #else
        hasProjects
        #endif
    }
    /// In the Mac's Settings window, not a sheet.
    let inWindow: Bool
    @Environment(\.dismiss) private var dismiss

    /// What the Mac's Settings scene shows: Settings as the host can have
    /// them (sign-in and compiler where it compiles).
    public init() {
        self.init(hasProjects: ShakerHost.service?.supportsProjects() ?? false, inWindow: true)
    }

    @Binding private var nextRenderer: String?
    @AppStorage("dev.isomer.shaker.graphics.nextRenderer") private var savedShellRenderer = "component"
    @AppStorage("dev.isomer.shaker.graphics.projectRenderer") private var projectRenderer = "component"

    init(hasProjects: Bool, inWindow: Bool = false, nextRenderer: Binding<String?> = .constant(nil)) {
        _nextRenderer = nextRenderer
        self.hasProjects = hasProjects
        self.inWindow = inWindow
    }

    // A linked shell and the Settings window share the same preferences
    // domain. Browser and Android choices go through the host command.
    private var rendererChoice: (component: String, active: String, next: Binding<String>)? {
        if let host = ShakerHost.service, host.supports("shell-renderer") {
            let active = host.supports("shell-metal") ? "MetalRenderer" : "SwiftUI"
            return ("SwiftUI", active, $savedShellRenderer)
        }
        let environment = ProcessInfo.processInfo.environment
        guard let component = environment["ISOMER_COMPONENT_RENDERER"],
              let active = environment["ISOMER_RENDERER_ACTIVE"] else { return nil }
        let saved = environment["ISOMER_RENDERER_NEXT"] == "MetalRenderer" ? "metal" : "component"
        return (component, active, Binding(
            get: { nextRenderer ?? saved },
            set: { nextRenderer = $0 }
        ))
    }

    @State private var key = ""
    @State private var hasKey = OpenRouter.hasKey
    @State private var model = WebSettings.model
    @State private var signInError: String?
    /// What runs a build in the app (a host with the "engines" capability:
    /// the iPhone's AppleRun.Engine reads it).
    @AppStorage("shaker.engine") private var engine = "wasmKit"
    /// Whether a run shows its engine's timings over it (a host with the
    /// "timings" capability). Off by default.
    @AppStorage("shaker.showTimings") private var showTimings = false

    public var body: some View {
        NavigationStack {
            Form {
                if let choice = rendererChoice {
                    Section {
                        LabeledContent("Running with", value: choice.active)
                        Picker("Next launch", selection: choice.next) {
                            Text(choice.component).tag("component")
                            Text("MetalRenderer").tag("metal")
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("shaker-renderer")
                    } header: {
                        Text("Shaker renderer")
                    } footer: {
                        Text("Reload the page or quit and reopen Shaker to apply your choice.")
                    }
                }
                if ShakerHost.service?.supports("project-renderer") == true {
                    Section {
                        Picker("Project renderer", selection: $projectRenderer) {
                            Text(ShakerHost.service?.supports("web-project") == true ? "DOM" : "SwiftUI")
                                .tag("component")
                            Text("MetalRenderer").tag("metal")
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("project-renderer")
                    } header: {
                        Text("Project renderer")
                    } footer: {
                        if ShakerHost.service?.supports("web-project-dom-only") == true {
                            Text("WebGPU is unavailable in this browser. Projects will run with DOM.")
                        } else {
                            Text("Applies the next time you run a project. This choice is independent of the Shaker renderer.")
                        }
                    }
                }
                if hasProjects, ShakerHost.service?.supports("sign-in") == true {
                    Section {
                        Button(hasKey ? "Sign in to OpenRouter again" : "Sign in with OpenRouter") {
                            Task { @MainActor in
                                do {
                                    if let key = try await ShakerHost.service?.signIn(), !key.isEmpty {
                                        OpenRouter.setKey(key)
                                    }
                                    hasKey = OpenRouter.hasKey
                                } catch {
                                    signInError = "\(error)"
                                }
                            }
                        }
                        .accessibilityIdentifier("sign-in")
                        if let signInError { Text(signInError).font(.footnote).foregroundColor(.red) }
                    } footer: {
                        Text("Links your OpenRouter account: the agent's usage is billed to it. Or paste a key below.")
                    }
                }
                if showsAgentSettings {
                    Section {
                        TextField("OpenRouter API key (sk-or-…)", text: $key)
                            .plainTextEntry()
                            .accessibilityIdentifier("api-key")
                        Button(hasKey ? "Replace key" : "Save key") {
                            OpenRouter.setKey(key.trimmed)
                            hasKey = !key.isEmpty
                            key = ""
                        }
                        .disabled(key.trimmed.isEmpty)
                    } header: {
                        Text("Agent")
                    } footer: {
                        Text(hasKey ? "A key is stored on this device only. Usage is billed to your OpenRouter account." : "Create a key at openrouter.ai/keys. It stays on this device.")
                    }
                    Section {
                        TextField("Model id", text: $model)
                            .plainTextEntry()
                            .onSubmit { WebSettings.model = model.trimmed }
                            .accessibilityIdentifier("model-id")
                        Button("Use this model") { WebSettings.model = model.trimmed }
                            .disabled(model.trimmed.isEmpty)
                    } header: {
                        Text("Model")
                    } footer: {
                        Text("Any OpenRouter model id that supports tools, e.g. anthropic/claude-sonnet-5, openai/gpt-5.2, z-ai/glm-5.")
                    }
                }
                if hasProjects, ShakerHost.service?.supports("engines") == true
                    || ShakerHost.service?.supports("timings") == true {
                    Section {
                        if ShakerHost.service?.supports("engines") == true {
                            Picker("Engine", selection: $engine) {
                                Text("WasmKit (interpreter)").tag("wasmKit")
                                Text("Web view (JIT)").tag("webView")
                            }
                            .accessibilityIdentifier("run-engine")
                        }
                        if ShakerHost.service?.supports("timings") == true {
                            Toggle("Show timings", isOn: $showTimings)
                                .accessibilityIdentifier("show-timings")
                        }
                    } header: {
                        Text("Run")
                    } footer: {
                        Text(ShakerHost.service?.supports("engines") == true
                            ? "What runs a build in the app; the app draws it either way. The web view runs it with WebKit's JIT, out of sight. Run on the web draws it as a web page instead. The next run takes the change. Show timings puts the engine's first frame and event-to-frame times under a run."
                            : "Show timings puts the engine's first frame and event-to-frame times under a run.")
                    }
                }
                if hasProjects {
                    Section("Compiler") {
                        Text(ShakerHost.service?.toolchainStatus() ?? "no host").font(.footnote)
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: AppInfo.version)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                if !inWindow {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }
}
