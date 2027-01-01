#if canImport(ShakerWorkspace)
import Foundation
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
    let runtime: String
    let content: AnyView?
    let guest: AppleRun?
    private var onStop: (() -> Void)?

    init(title: String, paths: [String], content: AnyView, runtime: String = "Native", onStop: @escaping () -> Void = {}) {
        self.title = title
        self.paths = paths
        self.content = content
        self.runtime = runtime
        self.onStop = onStop
        guest = nil
    }

    init(title: String, paths: [String], wasm: Data, savedProjectID: String? = nil) {
        self.title = title
        self.paths = paths
        runtime = "Wasm"
        content = nil
        // Only an explicit Run of a checked, pre-existing library entry
        // can use its own persistent app identity. Folder builds and
        // source previews receive a new isolated runtime every time.
        let guest = AppleRun(editorGuest: savedProjectID == nil)
        self.guest = guest
        guest.start(.init(wasm: wasm, label: title, projectID: savedProjectID ?? id.uuidString, environment: [:]))
    }

    func stop() {
        guest?.stop()
        onStop?()
        onStop = nil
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
                    content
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
                RunInspector(instance: instance, visible: inspecting)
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
    let visible: Bool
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
                LabeledContent("Runtime", value: instance.runtime)
            }
            if instance.guest != nil {
                Section("View hierarchy") {
                    Text(verbatim: tree).font(.caption.monospaced()).textSelection(.enabled)
                        .accessibilityIdentifier("run-hierarchy")
                    Button("Refresh", action: inspect)
                }
                Section("Console") {
                    Text(verbatim: logs).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            Section("Build Inputs") {
                ForEach(instance.paths, id: \.self) { path in
                    Text(verbatim: path).font(.caption).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        // SwiftUI may construct this column while hidden, before the
        // Wasm guest publishes a tree. Snapshot upon presentation as well
        // as on explicit Refresh. Stop waiting when this run disappears.
        .task(id: visible) {
            guard visible, let guest = instance.guest else { return }
            inspect()
            for _ in 0..<40 {
                guard !Task.isCancelled, guest.current != nil, guest.model?.tree == nil else { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            if !Task.isCancelled { inspect() }
        }
    }
}

#if os(macOS)
/// Kept outside WindowGroup so closing the player cannot close a document
/// or create another editor. A failed build never reaches present(_:).
@MainActor @Observable final class ProjectRunWindow {
    static let shared = ProjectRunWindow()
    private(set) var instance: ProjectInstance?
    var isOpen: Bool { instance != nil }
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var delegate: CloseDelegate?

    private final class CloseDelegate: NSObject, NSWindowDelegate {
        var closed: (() -> Void)?
        func windowWillClose(_ notification: Notification) { closed?() }
    }

    func present(_ next: ProjectInstance) {
        stop()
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

    func show() { window?.makeKeyAndOrderFront(nil) }

    func stop() {
        window?.close()
        if instance != nil { clear() }
    }

    private func clear() {
        let previous = instance
        instance = nil
        window?.delegate = nil
        delegate = nil
        window = nil
        previous?.stop()
    }
}
#endif
#endif
