// Shaker on Apple platforms: the shared shell (shared/app) against
// Apple's SwiftUI, with the host (AppleHost) and the platform's views (the
// run's WasmView, the highlighted code editor) installed before it starts.

import ShakerServices
import ShireworksKit
import SwiftUI
#if os(macOS)
import AppKit
#if canImport(ShakerStudio)
import ShakerStudio
#endif
#endif

#if !canImport(ShakerPreviewWorker)
@main
#endif
struct ShakerApp: App {
    #if os(macOS) && canImport(ShakerProjectLibrary)
    @NSApplicationDelegateAdaptor(EditorTerminationDelegate.self) private var editorTermination
    #endif

    init() {
        ShakerHost.service = AppleHost()
        #if os(macOS) && canImport(ShakerStudio)
        installSceneCompiler()
        #endif
        NSLog("[shaker] shell renderer: %@", AppleHost.shellRenderer == "metal" ? "MetalRenderer" : "SwiftUI")
        ShakerSurfaces.run = { onStopped in AnyView(AppleRunSurface(onStopped: onStopped)) }
        // A shake is the run cover's way out, so the kit's shake stands down
        // while it is up (on the view presenting it: a cover's preferences
        // don't reach the views behind it).
        ShakerSurfaces.whileRunning = { content, running in AnyView(content.shakeToReportPaused(running)) }
        ShakerSurfaces.codeEditor = { text, fileName in AnyView(CodeEditor(text: text, fileName: fileName)) }
        // Each shake to all three of the app's listeners (ShakeRelay.swift).
        ShakeRelay.start()
    }

    #if os(iOS)
    /// The lab phone's tests (isomer's benchmarks/harness/ios_device) wait
    /// longer than its one-minute Auto-Lock, which then darkens and locks it:
    /// with ISO_SHAKER_KEEP_AWAKE=1 in the launch environment, which
    /// only a test or a debugger sets, the app keeps the screen on while it is
    /// in front. In every build, so that the tests can drive the one that is
    /// released.
    private static func keepAwakeForTests() {
        guard ProcessInfo.processInfo.environment["ISO_SHAKER_KEEP_AWAKE"] == "1" else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        NSLog("[shaker] idle timer off for a test (ISO_SHAKER_KEEP_AWAKE)")
    }
    #endif

    @ViewBuilder private var shell: some View {
        if AppleHost.shellRenderer == "metal" {
            MetalShellView()
        } else {
            ShakerRoot()
        }
    }

    private var workspace: some View {
        // Shireworks' kit: the build it is, written for Applications at
        // each launch, its update sheet, crash reports, and a shake to
        // file an issue for someone signed in to the shared GitHub
        // sign-in, where the build carries its keys (CI's:
        // ShireworksRepository and the rest, //tools/signing).
        shell.shireworks()
            #if os(iOS)
            .onAppear(perform: Self.keepAwakeForTests)
            #endif
            #if os(macOS)
            // The sidebar at its narrowest beside a project's source and
            // its bar's three buttons.
            .frame(minWidth: 720, minHeight: 480)
            .onOpenURL { url in
                ShakerActions.shared.openDocument(url)
            }
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            #endif
    }

    var body: some Scene {
        #if os(macOS)
        Window("Shaker", id: "workspace") {
            workspace
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1280, height: 820)
        .windowResizability(.contentMinSize)
        .commands { ShakerMenuCommands() }
        #else
        WindowGroup("Shaker") { workspace }
            .commands { ShakerMenuCommands() }
        #endif
        #if os(macOS)
        // Shaker › Settings… (⌘,): the Mac's place for them; the iPhone
        // and iPad have the sidebar's gear.
        Settings {
            ShakerSettings()
                // A grouped Form scrolls when the settings exceed the window.
                .formStyle(.grouped)
                .frame(minWidth: 720, idealWidth: 800, minHeight: 520, idealHeight: 620)
        }
        #endif
    }
}

/// Focus follows the editor window. Observing its actions in the App
/// itself would recreate the root view, which publishes new actions on
/// every render and can keep the main run loop busy indefinitely.
private struct ShakerMenuCommands: Commands {
    /// What the menu commands ask of the shell, and whether they can.
    private let actions = ShakerActions.shared
    #if os(macOS) && canImport(ShakerProjectLibrary)
    @FocusedValue(\.projectPanes) private var panes
    #endif

    #if os(macOS) && canImport(ShakerProjectLibrary)
    /// Source edits and MCP edits share SourceDraft, even after an autosave.
    /// Field editors and other windows retain their native undo managers.
    private func editHistory(redo: Bool) {
        let window = NSApp.keyWindow
        let text = window?.firstResponder as? NSTextView
        // A slider can leave an untouched inspector text field focused.
        // Give an in-progress text edit priority only while it has work.
        let field = text?.isFieldEditor == true ? text?.undoManager : nil
        let fieldCanStep = redo ? field?.canRedo : field?.canUndo
        if fieldCanStep != true, window?.attachedSheet == nil, window?.sheetParent == nil,
           CreativeWindow.editHistory(in: window, redo: redo) { return }
        if let panes, text?.isFieldEditor != true, window?.attachedSheet == nil,
           window?.sheetParent == nil, text == nil || text?.identifier?.rawValue == "shaker-source" {
            if redo { panes.redo() } else { panes.undo() }
        } else if let manager = text?.undoManager ?? window?.undoManager {
            if redo { manager.redo() } else { manager.undo() }
        }
    }
    #endif

    var body: some Commands {
        // File › New Project (⌘N), in place of New Window: one window
        // holds every project.
        CommandGroup(replacing: .newItem) {
            #if os(macOS) && canImport(ShakerProjectLibrary)
            if AppleHost.shellRenderer != "metal" {
                Button("New Project…") { actions.newPackage() }
                    .keyboardShortcut("n")
                    .disabled(!actions.canMakeProjects)
                Button("Open…") { actions.openPackage() }
                    .keyboardShortcut("o")
                    .disabled(!actions.canMakeProjects)
                ProjectNavigationButtons.quickOpen(panes)
                Button("Open Swift File…") { actions.request(.openFile) }
                    .disabled(!actions.canMakeProjects)
                Divider()
                Button("Export…") { panes?.export() }
                    .disabled(panes?.canExport != true)
                Menu("Projects") {
                    Button("Open Examples") { actions.request(.restoreExamples) }
                }
                Divider()
                Button("Show Recovery Copies in Finder") { actions.request(.revealRecovery) }
                Button("Show Backup in Finder") { actions.request(.revealBackups) }
            } else {
                Button("New Project…") { (ShellBridge.newProject ?? actions.newProject)() }
                    .keyboardShortcut("n").disabled(!actions.canMakeProjects)
            }
            #else
            Button("New Project…") { (ShellBridge.newProject ?? actions.newProject)() }
                .keyboardShortcut("n").disabled(!actions.canMakeProjects)
            #if os(macOS) && canImport(ShakerWorkspace)
            Button("New or Open Swift Package…") { actions.openPackage() }
                .keyboardShortcut("o").disabled(!actions.canMakeProjects)
            #endif
            #endif
        }
        #if os(macOS) && canImport(ShakerProjectLibrary)
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { editHistory(redo: false) }
                .keyboardShortcut("z")
            Button("Redo") { editHistory(redo: true) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        #endif
        // Project › Run (⌘R): the project open, as its bar's Run.
        CommandMenu("Project") {
            #if os(macOS) && canImport(ShakerMCP)
            if AppleHost.shellRenderer != "metal" {
                MCPSettingsButton()
                Divider()
            }
            #endif
            #if os(macOS) && canImport(ShakerProjectLibrary)
            Button("Run") {
                if let panes { panes.run() } else { (ShellBridge.run ?? actions.run)() }
            }
            .keyboardShortcut("r")
            .disabled(!(panes?.canRun ?? actions.projectOpen))
            Button("Stop") { ProjectRunWindow.shared.stop() }
                .keyboardShortcut(".").disabled(!ProjectRunWindow.shared.isOpen)
            #else
            Button("Run") { (ShellBridge.run ?? actions.run)() }
                .keyboardShortcut("r")
                .disabled(!actions.projectOpen)
            #endif
        }
        // View › Show Sidebar (⌃⌘S), and on the Mac below it Search
        // Projects.
        SidebarCommands()
        #if os(macOS) && canImport(ShakerStudio)
        StudioCommands()
        #endif
        #if os(macOS)
        // View › Search Projects (⌥⌘F, Mail's and Notes' key for
        // searching the list): the sidebar's field. ⌘F stays Edit ›
        // Find's, the code editor's find bar.
        CommandGroup(after: .sidebar) {
            #if canImport(ShakerProjectLibrary)
            ProjectNavigationButtons.reveal(panes)
            Button(panes?.previewVisible == true ? "Hide Preview" : "Show Preview") {
                panes?.togglePreview()
            }
            .keyboardShortcut(.return, modifiers: [.command, .option])
            .disabled(panes == nil)
            #endif
            Button("Search Projects") { focusProjectSearch() }
                .keyboardShortcut("f", modifiers: [.command, .option])
        }
        #endif
        // Help › Report a Bug… (⌥⌘B), the shake's twin on the Mac.
        ShakeKitCommands()
    }
}

#if os(macOS)
/// The sidebar's search field, given the keyboard: NavigationUI's
/// ListSearchChrome keeps its focus to itself, so it is found in the window
/// by its prompt (an iPad's is the system's .searchable, which this key isn't
/// offered for).
@MainActor
private func focusProjectSearch() {
    guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let root = window.contentView else { return }
    func field(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable,
           ["Search projects", "Projects and files"].contains(field.placeholderString ?? field.placeholderAttributedString?.string ?? "") {
            return field
        }
        for child in view.subviews {
            if let found = field(in: child) { return found }
        }
        return nil
    }
    if let found = field(in: root) { window.makeFirstResponder(found) }
}
#endif
