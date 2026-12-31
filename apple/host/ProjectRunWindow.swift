#if canImport(ShakerWorkspace) && canImport(Orbit)
import Foundation
import Orbit
import ShakerWorkspace
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Each Run owns a separate application instance. The source preview
/// doesn't share its engine, world, inspector selection or camera.
@MainActor final class ProjectInstance: Identifiable {
    let id = UUID()
    let title: String
    let paths: [String]
    let content: AnyView?
    let notice: String?
    let orbit: OrbitSession?
    let guest: AppleRun?

    init(title: String, paths: [String], orbit: OrbitSession? = nil, notice: String? = nil, content: AnyView) {
        self.notice = notice
        self.title = title
        self.paths = paths
        self.orbit = orbit
        self.content = content
        guest = nil
    }

    init(title: String, paths: [String], wasm: Data, savedProjectID: String? = nil) {
        self.title = title
        self.paths = paths
        orbit = nil
        content = nil
        notice = nil
        // Only an explicit Run of a checked, pre-existing library entry
        // can use its own persistent app identity. Folder builds and
        // source previews receive a new isolated runtime every time.
        let guest = AppleRun(editorGuest: savedProjectID == nil)
        self.guest = guest
        guest.start(.init(wasm: wasm, label: title, projectID: savedProjectID ?? id.uuidString, environment: [:]))
    }

    func stop() { guest?.stop() }
}

struct ExampleNotice: View {
    let message: String

    var body: some View {
        Label {
            Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityIdentifier("built-in-example-notice")
    }
}

struct RunningProject: View {
    let instance: ProjectInstance
    let close: () -> Void
    @State private var inspecting = false

    var body: some View {
        NavigationStack {
            Group {
                if let guest = instance.guest {
                    AppleRunSurface(run: guest, onStopped: close)
                } else if let content = instance.content {
                    VStack(spacing: 0) {
                        if let message = instance.notice { ExampleNotice(message: message) }
                        content
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(instance.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Label("Close", systemImage: "xmark") }
                        .accessibilityIdentifier("stop-running-app")
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button { inspecting.toggle() } label: {
                        Label(inspecting ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
                    }
                    .accessibilityIdentifier("show-inspector")
                    .help(inspecting ? "Hide Inspector" : "Show Inspector")
                    .keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
            .inspector(isPresented: $inspecting) {
                Group {
                    if let session = instance.orbit {
                        OrbitInspector(session: session)
                            #if os(macOS)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                if ProjectRunWindow.shared.detachedOrbitID == instance.id {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Detached from editor").font(.headline)
                                            .accessibilityIdentifier("detached-orbit-run")
                                        Text("Gravity.swift edits won’t reach this flight. To replace it, open Orbit and choose Project → Run.")
                                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.bar)
                                }
                            }
                            #endif
                    } else { RunInspector(instance: instance) }
                }
                .inspectorColumnWidth(min: 245, ideal: 285, max: 440)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
            }
        }
        .id(instance.id)
    }
}

private struct RunInspector: View {
    let instance: ProjectInstance
    @State private var tree = ""
    @State private var logs = ""

    private func inspect() {
        guard let guest = instance.guest else { return }
        tree = guest.treeDump(maxLines: 200)
        logs = String(guest.logs.suffix(16_384))
    }

    var body: some View {
        Form {
            Section("Application") {
                LabeledContent("Product", value: instance.title)
                LabeledContent("Runtime", value: instance.guest == nil ? "Bundled example" : "Wasm")
                if instance.guest == nil {
                    Text("This example uses the build included with Shaker. Rebuild the package with SwiftPM to run structural changes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if instance.guest != nil {
                Section("View hierarchy") {
                    Text(verbatim: tree).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Refresh", action: inspect)
                }
                Section("Console") {
                    Text(verbatim: logs).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            Section("Sources") {
                ForEach(instance.paths, id: \.self) { path in
                    Text(verbatim: path).font(.caption).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: inspect)
    }
}

#if os(macOS)
/// Kept outside WindowGroup so closing the player cannot close a document
/// or create another editor. A failed build never reaches present(_:).
@MainActor @Observable final class ProjectRunWindow {
    static let shared = ProjectRunWindow()
    private(set) var instance: ProjectInstance?
    private(set) var detachedOrbitID: UUID?
    var isOpen: Bool { instance != nil }
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var delegate: CloseDelegate?

    private final class CloseDelegate: NSObject, NSWindowDelegate {
        var closed: (() -> Void)?
        func windowWillClose(_ notification: Notification) { closed?() }
    }

    func present(_ next: ProjectInstance) {
        stop()
        next.orbit?.requestInitialFocus()
        let delegate = CloseDelegate()
        let id = next.id
        let scene = RunningProject(instance: next) { [weak self] in
            if self?.instance?.id == id { self?.stop() }
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: scene))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.title = next.title
        window.identifier = NSUserInterfaceItemIdentifier("Shaker.Product")
        window.minSize = NSSize(width: 380, height: 360)
        window.setContentSize(NSSize(width: 960, height: 680))
        window.center()
        window.setFrameAutosaveName("ShakerProduct")
        delegate.closed = { [weak self] in
            guard let self, self.instance?.id == id else { return }
            self.clear()
        }
        window.delegate = delegate
        self.delegate = delegate
        self.window = window
        instance = next
        window.makeKeyAndOrderFront(nil)
    }

    // Editor views can overlap during navigation. Only the original editor
    // holds this Run ID, even when a new editor opens the very same package.
    func setEditorVisible(_ visible: Bool, for runID: UUID?) {
        guard let runID, instance?.id == runID, instance?.orbit != nil else { return }
        detachedOrbitID = visible ? nil : runID
    }

    func show() { window?.makeKeyAndOrderFront(nil) }

    func stop() {
        window?.close()
        if instance != nil { clear() }
    }

    private func clear() {
        let previous = instance
        instance = nil
        detachedOrbitID = nil
        window?.delegate = nil
        delegate = nil
        window = nil
        previous?.stop()
    }
}
#endif
#endif
