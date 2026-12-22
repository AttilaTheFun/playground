// The Playground on Apple platforms: the shared shell (shared/app) against
// Apple's SwiftUI, with the host (AppleHost) and the platform's views (the
// run's WasmView, the highlighted code editor) installed before it starts.

import PlaygroundServices
import ShireworksKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct PlaygroundApp: App {
    /// What the menu commands ask of the shell, and whether they can.
    @State private var actions = PlaygroundActions.shared

    init() {
        PlaygroundHost.service = AppleHost()
        NSLog("[playground] shell renderer: %@", AppleHost.shellRenderer == "metal" ? "MetalRenderer" : "SwiftUI")
        PlaygroundSurfaces.run = { onStopped in AnyView(AppleRunSurface(onStopped: onStopped)) }
        // A shake is the run cover's way out, so the kit's shake stands down
        // while it is up (on the view presenting it: a cover's preferences
        // don't reach the views behind it).
        PlaygroundSurfaces.whileRunning = { content, running in AnyView(content.shakeToReportPaused(running)) }
        PlaygroundSurfaces.codeEditor = { text, fileName in AnyView(CodeEditor(text: text, fileName: fileName)) }
        // Each shake to all three of the app's listeners (ShakeRelay.swift).
        ShakeRelay.start()
    }

    #if os(iOS)
    /// The lab phone's tests (isomer's benchmarks/harness/ios_device) wait
    /// longer than its one-minute Auto-Lock, which then darkens and locks it:
    /// with ISO_PLAYGROUND_KEEP_AWAKE=1 in the launch environment, which
    /// only a test or a debugger sets, the app keeps the screen on while it is
    /// in front. Never in a Production build (its Info.plist's BuildVariant,
    /// which signing writes).
    private static func keepAwakeForTests() {
        guard ProcessInfo.processInfo.environment["ISO_PLAYGROUND_KEEP_AWAKE"] == "1",
              (Bundle.main.object(forInfoDictionaryKey: "BuildVariant") as? String)?.lowercased() != "production"
        else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        NSLog("[playground] idle timer off for a test (ISO_PLAYGROUND_KEEP_AWAKE)")
    }
    #endif

    @ViewBuilder private var shell: some View {
        if AppleHost.shellRenderer == "metal" {
            MetalShellView()
        } else {
            PlaygroundRoot()
        }
    }

    var body: some Scene {
        WindowGroup("Playground") {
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
                // The sidebar at its narrowest beside a project's chat and
                // its bar's three buttons.
                .frame(minWidth: 720, minHeight: 480)
                #endif
        }
        #if os(macOS)
            // The sidebar at its default width beside a chat as wide as
            // Visor's.
            .defaultSize(width: 1280, height: 820)
            .windowResizability(.contentMinSize)
        #endif
        .commands {
            // File › New Project (⌘N), in place of New Window: one window
            // holds every project.
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { (ShellBridge.newProject ?? actions.newProject)() }
                    .keyboardShortcut("n")
                    .disabled(!actions.canMakeProjects)
            }
            // Project › Run (⌘R): the project open, as its bar's Run.
            CommandMenu("Project") {
                Button("Run") { (ShellBridge.run ?? actions.run)() }
                    .keyboardShortcut("r")
                    .disabled(!actions.projectOpen)
            }
            // View › Show Sidebar (⌃⌘S), and on the Mac below it Search
            // Projects.
            SidebarCommands()
            #if os(macOS)
            // View › Search Projects (⌥⌘F, Mail's and Notes' key for
            // searching the list): the sidebar's field. ⌘F stays Edit ›
            // Find's, the code editor's find bar.
            CommandGroup(after: .sidebar) {
                Button("Search Projects") { focusProjectSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
            }
            #endif
            // Help › Report a Bug… (⌥⌘B), the shake's twin on the Mac.
            ShakeKitCommands()
        }
        #if os(macOS)
        // Playground › Settings… (⌘,): the Mac's place for them; the iPhone
        // and iPad have the sidebar's gear.
        Settings {
            PlaygroundSettings()
                // A grouped Form scrolls when the settings exceed the window.
                .formStyle(.grouped)
                .frame(minWidth: 540, minHeight: 480)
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
