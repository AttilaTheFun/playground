#if os(WASI)
import Foundation
import SwiftUI

struct BrowserProjectMenu: View {
    let create: () -> Void
    let reopenOrbit: (() -> Void)?
    let opened: (BrowserFolder, String) throws -> Void
    @State private var importing = false
    @State private var failure: String?

    var body: some View {
        Menu {
            Button("Open…", systemImage: "folder") { choose() }
            Button("New Project…", systemImage: "doc.badge.plus", action: create)
            if let reopenOrbit {
                Button("Open Orbit", systemImage: "globe.americas", action: reopenOrbit)
            }
            Button("Open Orbit ZIP…", systemImage: "doc.zipper") { choose(archive: true) }
            if BrowserProjectHost.service?.hasOrbit() == true {
                Button("New Orbit Project", systemImage: "globe.americas") { newOrbit() }
            }
        } label: {
            Label("Project Options", systemImage: "plus")
        }
        .accessibilityIdentifier("project-options")
        .help("Open a folder of Swift files in this browser or create a project")
        .disabled(importing)
        .alert("Couldn’t open the project", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK") { failure = nil } } message: {
            Text(failure ?? "")
        }
    }

    private func newOrbit() {
        guard !importing else { return }
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                let copy = try await BrowserProjectHost.copyOrbit(link: nil)
                try opened(copy, "Orbit")
            } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            }
        }
    }

    private func choose(archive: Bool = false) {
        guard !importing else { return }
        // Start synchronously while the browser counts this gesture.
        guard let picker = BrowserProjectHost.service, archive ? picker.chooseOrbitZIP() : picker.choose() else {
            failure = archive ? "This browser couldn’t open the file picker. Try again."
                : "This browser couldn’t open a folder picker. Try Open again in a browser that supports folder selection."
            return
        }
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                if let (folder, name) = try await BrowserProjectHost.collect(picker, archive: archive) {
                    try opened(folder, name)
                }
            } catch {
                failure = (error as? LocalizedError)?.errorDescription
                    ?? "Check access to the selected Swift files and storage for this site, then try again."
            }
        }
    }
}

struct BrowserFolderPage: View {
    let folder: BrowserFolder
    let active: () -> Bool
    let reveal: () -> Void
    @State private var searching = false
    @State private var showingFiles = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var request: UUID?
    @State private var running = false
    @State private var diagnostics: String?
    @State private var confirmReload = false
    @State private var retry: BrowserProgram.Action?
    @State private var preview: String?
    @State private var approval: UUID?
    @State private var live: Live?
    private struct Live {
        let id: String
        let build: BrowserOrbit
        var revision: UUID
    }

    // A failed save never reaches the compiler, so it cannot send a
    // status to replace “Saving”. Keep the same flight mounted for Retry.
    private var previewTitle: Binding<String?> {
        Binding(get: {
            if live != nil, preview != nil, !folder.saved, folder.error != nil {
                return "Previous version · Save failed"
            }
            return preview
        }, set: { preview = $0 })
    }

    var body: some View {
        let slot = folder.selected
        VStack(alignment: .leading, spacing: 10) {
            actions
            BrowserPreviewLayout(title: previewTitle, content: editor(slot), liveFlight: live != nil)
            if let error = folder.error {
                if sizeClass == .compact {
                    Text(error).font(.footnote)
                    recoveryActions.buttonStyle(.bordered)
                } else {
                    HStack {
                        Text(error).font(.footnote)
                        recoveryActions
                    }
                }
            }
        }
        .padding()
        .onAppear {
            if folder.text == nil { Task { @MainActor in await folder.select(slot) } }
        }
        .alert("Discard your changes and reload?", isPresented: $confirmReload) {
            Button("Reload Saved File", role: .destructive) {
                Task { @MainActor in await folder.select(slot, discardDraft: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Reload replaces the text in this editor with the file saved in this browser.")
        }
        .onDisappear { cancel() }
        .sheet(isPresented: $searching) {
            BrowserQuickOpen(folder: folder) { searching = false }
        }
        .sheet(isPresented: $showingFiles) {
            BrowserProjectFiles(folder: folder) { showingFiles = false }
        }
        .alert("Preview Gravity.swift live?", isPresented: Binding(
            get: { approval != nil }, set: { if !$0 { approval = nil } }
        )) {
            Button("Start Live Preview") {
                guard approval == folder.revision, supportsLive else { return }
                approval = nil
                run(.product("Orbit"), inEditor: true)
            }
            Button("Cancel", role: .cancel) { approval = nil }
        } message: {
            Text("Run gravityV1 and each saved edit in this browser. Stop Preview to disconnect. This flight won’t change your checkpoint.")
        }
        .onChange(of: folder.revision) { _ in
            approval = nil
            // Reopening even the same path can read another tab's changes.
            // Only launch and the local editor binding may approve an edit.
            if live?.revision != folder.revision || !supportsLive { cancel() }
        }
        .task(id: live?.id) { @MainActor in
            if let live { await receive(live) }
        }
        .task(id: folder.saved ? live?.revision : nil) { @MainActor in
            if let live, folder.saved { await submit(live) }
        }
        .browserBuildError($diagnostics) {
            if let retry { run(retry) }
        }
        .runCover(isPresented: $running, title: folder.product.isEmpty ? "Running App" : folder.product)
    }

    private var recoveryActions: some View {
        HStack(spacing: 16) {
            if folder.text != nil {
                Button("Save a Copy") {
                    if let text = folder.text, let name = folder.path.split(separator: "/").last {
                        BrowserProjectHost.service?.downloadSource(name: String(name), text: text)
                    }
                }
            }
            if folder.conflict {
                Button("Reload") { confirmReload = true }
            } else if !folder.items.isEmpty {
                Button("Retry") { Task { @MainActor in await folder.retry() } }
            }
        }
    }

    @ViewBuilder private func editor(_ slot: Int) -> some View {
        if folder.text != nil {
            CodeEditorView(text: Binding(
                get: { folder.text ?? "" },
                set: {
                    guard active(), slot == folder.selected else { return }
                    if let live, live.revision != folder.revision { cancel() }
                    folder.edit($0, slot: slot)
                    // Revoke an in-flight candidate synchronously with the keystroke.
                    if let live {
                        self.live?.revision = folder.revision
                        _ = BrowserProjectHost.service?.reviseOrbit(session: live.id,
                            revision: folder.revision.uuidString, source: "")
                        preview = "Saving Gravity.swift…"
                    }
                }
            ), fileName: folder.path)
            .id(slot)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var actions: some View {
        HStack {
            if let package = folder.package, !package.products.isEmpty {
                Menu {
                    ForEach(package.products) { product in
                        Button {
                            folder.chooseProduct(product.name)
                        } label: {
                            Label(product.name, systemImage: product.name == folder.product ? "checkmark" :
                                    product.kind == .executable ? "app" : "square.stack.3d.up")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(folder.product).lineLimit(1)
                        Image(systemName: "chevron.down")
                    }
                }
                .accessibilityLabel("Choose Product")
                .accessibilityIdentifier("choose-product")
            } else {
                Text("No Product").foregroundColor(.secondary)
            }
            if request != nil {
                ProgressView()
            } else if folder.package?.executableTargets[folder.product] != nil {
                Button { run(.product(folder.product)) } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel("Run Product")
                    .help("Run \(folder.product)")
                    .disabled(!folder.saved)
            }
            Spacer()
            Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Open Quickly")
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .help("Find a file in this browser copy")
            Button {
                if sizeClass == .compact { showingFiles = true } else { reveal() }
            } label: { Image(systemName: "scope") }
                .accessibilityLabel(sizeClass == .compact ? "Show Project Files" : "Reveal in Sidebar")
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .help("Reveal \(folder.path) in the sidebar")
            if request == nil {
                if folder.canRunFile && folder.product.isEmpty {
                    Button("Run File", systemImage: "play.fill") { run(.file) }
                        .help("Run only this SwiftUI app file")
                        .accessibilityIdentifier("run-file")
                }
                if live != nil {
                    Button(action: cancel) { Image(systemName: "stop.fill") }
                        .accessibilityLabel("Stop Preview")
                        .help("Stop Preview")
                } else if supportsLive {
                    Button { approval = folder.revision } label: { Image(systemName: "eye") }
                        .accessibilityLabel("Preview Gravity.swift")
                        .help("Play beside your Swift and try each saved edit")
                        .disabled(!folder.saved)
                } else if let source = folder.text, preview != nil || folder.canPreview {
                    BrowserPreviewButton(source: source, showing: preview != nil,
                                         choose: { run(.preview($0)) }, stop: cancel, fail: { diagnostics = $0 })
                        .id(folder.selected)
                }
            }
        }
    }

    private var supportsLive: Bool {
        folder.path == FlightRemix.path && BrowserOrbit.matches(.product("Orbit"), in: folder)
            && BrowserProjectHost.service?.hasOrbit() == true
    }

    /// A new revision cancels this task. The read also checks the other
    /// files against the launch snapshot in case another tab changed them.
    private func submit(_ previewing: Live) async {
        let revision = previewing.revision
        func current() -> Bool {
            !Task.isCancelled && active() && live?.id == previewing.id &&
                live?.revision == revision && folder.revision == revision && folder.saved && supportsLive
        }
        do {
            try await Task.sleep(for: .milliseconds(90))
            guard current() else { return }
            let source = try await previewing.build.gravity(in: folder, revision: revision)
            guard current() else { return }
            guard BrowserProjectHost.service?.reviseOrbit(session: previewing.id,
                revision: revision.uuidString, source: source) == true else { cancel(); return }
            preview = "Checking Gravity.swift…"
        } catch {
            if current() { preview = "Previous version · " + String(describing: error) }
        }
    }

    private func receive(_ previewing: Live) async {
        guard let service = BrowserProjectHost.service else { return }
        while !Task.isCancelled, active(), live?.id == previewing.id {
            let next = try? await service.orbitStatus(session: previewing.id)
            guard !Task.isCancelled, live?.id == previewing.id, active() else { return }
            guard let next, !next.isEmpty else { cancel(); return }
            let parts = next.split(separator: "\n", maxSplits: 1)
            if parts.count == 2, parts[0] == folder.revision.uuidString,
               live?.revision == folder.revision, folder.saved {
                preview = String(parts[1])
            }
        }
    }

    private func cancel() {
        approval = nil
        request = nil
        retry = nil
        if let live {
            self.live = nil
            preview = nil
            _ = BrowserProjectHost.service?.stopOrbit(session: live.id)
        } else if preview != nil {
            preview = nil
            ShakerHost.service?.stop()
        }
    }

    private func run(_ action: BrowserProgram.Action, inEditor: Bool = false) {
        guard request == nil, active() else { return }
        cancel()
        retry = inEditor ? nil : action
        let id = UUID()
        request = id
        Task { @MainActor in
            defer { if request == id { request = nil } }
            var program: BrowserProgram?
            do {
                if BrowserOrbit.matches(action, in: folder) {
                    let session = inEditor ? id.uuidString : ""
                    let build = try await ProjectBuilds.shared.runOrbit(in: folder, session: session) {
                        request == id && active()
                    }
                    guard request == id, active() else {
                        if inEditor { _ = BrowserProjectHost.service?.stopOrbit(session: session) }
                        else { ShakerHost.service?.stop() }
                        return
                    }
                    if inEditor {
                        live = Live(id: session, build: build, revision: folder.revision)
                        preview = "Starting Orbit…"
                    } else {
                        running = true
                    }
                    return
                }
                let build = try await BrowserProgram(action, in: folder)
                program = build
                _ = try await ProjectBuilds.shared.run(project: build.project, source: build.source,
                                                       browserTarget: !build.targetFiles.isEmpty, beforeLaunch: {
                    try await build.validate(in: folder)
                }) {
                    request == id && active() && build.isCurrent(in: folder)
                }
                guard request == id, active() else { return }
                if let name = build.previewName { preview = name }
                else { running = true }
            } catch {
                if request == id, active() {
                    let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                    diagnostics = program?.diagnostics(message) ?? message
                }
            }
        }
    }
}
#endif
