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

    /// What the menu commands ask of the shell, and whether they can.
    @State private var actions = ShakerActions.shared
    #if os(macOS) && canImport(ShakerProjectLibrary)
    @FocusedValue(\.projectPanes) private var panes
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

    var body: some Scene {
        WindowGroup("Shaker") {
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
                #endif
        }
        #if os(macOS)
            // The sidebar at its default width beside a source view as wide as
            // Visor's.
            .defaultSize(width: 1280, height: 820)
            .windowResizability(.contentMinSize)
        #endif
        .commands {
            // File › New Project (⌘N), in place of New Window: one window
            // holds every project.
            CommandGroup(replacing: .newItem) {
                #if os(macOS) && canImport(ShakerWorkspace)
                if AppleHost.shellRenderer != "metal" {
                    #if canImport(ShakerProjectLibrary)
                    Button("New Swift Package…") { actions.newPackage() }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                        .disabled(!actions.canMakeProjects)
                    Button("Open Swift File or Package…") { actions.openPackage() }
                        .keyboardShortcut("o")
                        .disabled(!actions.canMakeProjects)
                    #else
                    Button("New or Open Swift Package…") { actions.openPackage() }
                        .keyboardShortcut("o")
                        .disabled(!actions.canMakeProjects)
                    #endif
                }
                #endif
                Button("New Project…") { (ShellBridge.newProject ?? actions.newProject)() }
                    .keyboardShortcut("n")
                    .disabled(!actions.canMakeProjects)
            }
            // Project › Run (⌘R): the project open, as its bar's Run.
            CommandMenu("Project") {
                #if os(macOS) && canImport(ShakerMCP)
                if AppleHost.shellRenderer != "metal" {
                    MCPSettingsButton()
                    Divider()
                }
                #endif
                Button("Run") { (ShellBridge.run ?? actions.run)() }
                    .keyboardShortcut("r")
                    .disabled(!actions.projectOpen)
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
                if let panes {
                    Button(panes.sourceVisible ? "Hide Source" : "Show Source", action: panes.toggleSource)
                        .keyboardShortcut(.return, modifiers: [.command, .option])
                    Button(panes.inspectorVisible ? "Hide Inspector" : "Show Inspector", action: panes.toggleInspector)
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
                #endif
                Button("Search Projects") { focusProjectSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
            }
            #endif
            // Help › Report a Bug… (⌥⌘B), the shake's twin on the Mac.
            ShakeKitCommands()
        }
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
           (field.placeholderString ?? field.placeholderAttributedString?.string) == "Search projects" {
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
