#if os(WASI) || (canImport(WasmKit) && canImport(IsomerSwiftUI) && canImport(ShakerWorkspace))
import Foundation
import SwiftUI
#if os(WASI)
typealias GuestReviewFolder = BrowserFolder
typealias GuestEditorCommit = @MainActor (WasmEditorSession, Data) async throws -> Void
#else
import ShakerWorkspace
typealias GuestReviewFolder = SwiftPackageFolder
typealias GuestEditorCommit = @MainActor (WasmEditorSession, Data) throws -> Void
#endif
#if os(macOS) || os(iOS)
import CryptoKit
import UniformTypeIdentifiers
#endif

/// Selecting an editor only displays this review. Reading a file, executing
/// the module and applying its proposed source change are separate actions.
@MainActor struct GuestEditorView: View {
    let package: GuestReviewFolder?
    let entry: GuestEditorCatalog.Entry
    let index: EditableSource
    let siteID: String
    let commit: GuestEditorCommit

    private var packageID: String {
        #if os(WASI)
        package?.id ?? ""
        #else
        package?.directory.identity ?? ""
        #endif
    }

    var body: some View {
        if let site = index.sites.first(where: { $0.id == siteID }) {
            GuestEditorReview(package: package, entry: entry, index: index, site: site, commit: commit)
                .id([packageID, entry.id, siteID])
        } else {
            Text("This declaration changed. Reopen the editor from the current source.")
        }
    }
}

private struct ReviewedEditorFile: Sendable {
    let artifact: GuestEditorArtifact
    let digest: String
    let byteCount: Int

    init(_ artifact: GuestEditorArtifact) {
        self.artifact = artifact
        #if os(WASI)
        byteCount = artifact.receipt.size
        digest = artifact.receipt.digest
        #else
        byteCount = artifact.data.count
        #if os(macOS) || os(iOS)
        digest = CryptoKit.SHA256.hash(data: artifact.data).map { String(format: "%02x", $0) }.joined()
        #else
        digest = ""
        #endif
        #endif
    }
}

@MainActor private struct GuestEditorReview: View {
    let package: GuestReviewFolder?
    let entry: GuestEditorCatalog.Entry
    let index: EditableSource
    let site: EditableSource.Site
    let commit: GuestEditorCommit

    private struct Running {
        let runtime: GuestEditorRuntime
        let session: WasmEditorSession
        let controls: [GuestEditorControl]
    }

    private struct Pending {
        let session: WasmEditorSession
        let reply: Data
        let proposal: WasmEditorSession.Proposal
    }

    #if os(WASI)
    @State private var chosenID: String?
    @State private var stale = false
    @State private var reloading = false
    #else
    @State private var choosing = false
    #endif
    @State private var file: ReviewedEditorFile?
    @State private var fields: Set<String> = []
    @State private var running: Running?
    @State private var session: WasmEditorSession?
    @State private var timeout: Task<Void, Never>?
    @State private var expiring = false
    @State private var pending: Pending?
    @State private var input: GuestTextInput?
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: entry.registration.symbol)
                        .font(.title).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.registration.name).font(.title2)
                        Text(entry.id).font(.caption.monospaced()).foregroundColor(.secondary)
                    }
                }
                if running == nil {
                    Text("\(site.name) · \(site.modelType) · \(site.path) · Line \(site.line)")
                        .font(.caption).foregroundColor(.secondary)
                }
                Divider()
                if expiring {
                    Text("Less than 30 seconds left. Review and apply your changes before the session ends.")
                        .font(.headline)
                }
                if let message { Text(message).foregroundColor(.secondary) }
                if let pending { confirmation(pending) }
                else if let running { panel(running).disabled(work != nil) }
                else if work != nil { ProgressView("Opening editor…") }
                else { permissions }
                if work != nil || running != nil || pending != nil {
                    Button("Cancel Session") { stop() }
                }
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .onDisappear {
            #if os(WASI)
            file = nil
            #endif
            stop()
        }
        .task(id: index) { stop() }
        #if os(macOS) || os(iOS)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "wasm") ?? .data]) { result in
            do {
                let url = try result.get()
                load {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try GuestEditorArtifact(selected: url)
                }
            } catch { message = error.localizedDescription }
        }
        #endif
    }

    @ViewBuilder private var permissions: some View {
        #if os(WASI)
        if stale {
            if let package {
                Button("Reload Project") { reload(package) }
                    .buttonStyle(.borderedProminent)
                    .disabled(reloading || package.writingContent || !package.saved)
            }
        } else {
            fileReview
        }
        #else
        fileReview
        #endif
    }

    @ViewBuilder private var fileReview: some View {
        Text("This is a third-party editor. Run it only if you trust the developer and have verified the file.")
        #if os(WASI)
        Button("Choose Wasm File…") { chooseBrowserFile() }
        #else
        if let path = entry.artifactPath, let package {
            Text(path).font(.caption)
            Button("Load from Package") { load { try entry.load(in: package) } }
        }
        #if os(macOS) || os(iOS)
        Button("Choose Wasm File…") { choosing = true }
        #endif
        #endif
        if let file {
            Text("\(file.artifact.name) · \(file.byteCount) bytes")
            if !file.digest.isEmpty {
                Text("SHA-256  " + file.digest).font(.caption.monospaced()).textSelection(.enabled)
            }
            Divider()
            Text("Choose what to share").font(.headline)
            Text("Only checked values go to the editor. Review and apply changes within two minutes.")
                .font(.caption)
            ForEach(site.fields) { field in
                Toggle(isOn: Binding(get: { fields.contains(field.name) }, set: { next in
                    if next { fields.insert(field.name) } else { fields.remove(field.name) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.name + "  ·  " + field.grantType)
                        Text(field.grantValue).font(.caption.monospaced())
                            .foregroundColor(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("guest-field-" + field.name)
                .accessibilityLabel(Text(field.name + " · " + field.grantType + " · " + field.grantValue))
                .disabled(field.value.utf8.count > WasmEditorSession.valueByteLimit || field.type == "CGFloat"
                          || (fields.count >= 32 && !fields.contains(field.name)))
            }
            Divider()
            Text("Preview up to \(WasmEditorSession.actionLimit) actions on one value. Run Once accepts several values and lets the editor propose a single change.")
                .font(.caption).foregroundColor(.secondary)
            HStack(spacing: 12) {
                Button("Start Preview") { launch(file.artifact, mode: .preview) }
                    .buttonStyle(.borderedProminent)
                    .disabled(fields.count != 1)
                Button("Run Once") { launch(file.artifact, mode: .singleAction) }
                    .disabled(fields.isEmpty)
            }
        }
    }

    private func panel(_ active: Running) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if active.session.mode == .preview {
                Text("Preview · \(active.session.previewCount) of \(WasmEditorSession.actionLimit) actions")
                    .font(.caption).foregroundColor(.secondary)
                Button("Review Changes") {
                    guard work == nil, input == nil, running?.runtime === active.runtime else { return }
                    do { try review(active.session, reply: active.session.finishPreview()) }
                    catch { fail(error) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(input != nil || !active.session.hasChanges)
            } else {
                Text("Editor controls · choose one action").font(.caption).foregroundColor(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                ForEach(GuestEditorControl.layout(active.controls), id: \.lowerBound) { range in
                    if range.count > 1 {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                            ForEach(range, id: \.self) { position in
                                editorControl(active.controls[position], in: active)
                            }
                        }
                    } else {
                        editorControl(active.controls[range.lowerBound], in: active)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(10)
            Divider()
        }
    }

    @ViewBuilder private func editorControl(_ control: GuestEditorControl, in active: Running) -> some View {
        switch control {
        case .label(let text): Text(text)
        case .button(_, let title):
            Button { send(control, to: active) } label: {
                Text(title).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(input != nil)
        case .textField(let id, let title, let value):
            GuestTextField(id: id, title: title, initial: value, input: $input) {
                send(control, to: active, text: $0)
            }
            .disabled(input != nil && input?.id != id)
            .id(ObjectIdentifier(active.runtime))
        case .toggle(_, let title, let isOn):
            Toggle(title, isOn: Binding(get: { isOn }, set: { next in
                if next != isOn { send(control, to: active) }
            }))
            .accessibilityLabel(Text(title))
            .disabled(input != nil)
        case .slider(_, let fraction):
            GuestEditorSlider(fraction: fraction) { send(control, to: active, fraction: $0) }
                .disabled(input != nil)
                .id(ObjectIdentifier(active.runtime))
        case .swatches(let rows):
            GuestEditorSwatches(rows: rows) { send($0.action, to: active) }
                .frame(maxWidth: CGFloat(rows.first?.count ?? 1) * 72 - 2)
                .frame(maxWidth: .infinity)
                .disabled(input != nil)
        }
    }

    private func confirmation(_ change: Pending) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Review source change").font(.headline)
            if change.session.mode == .preview {
                Text("Apply saves this preview as one change. Undo restores the original value. Cancel or let the two minutes run out to discard the preview.")
                    .font(.caption)
            }
            Text(change.proposal.field).font(.body.monospaced())
            Text("Current value").font(.caption)
            Text(change.proposal.previous.debugDescription).font(.body.monospaced())
            Text("Proposed value").font(.caption)
            Text(change.proposal.value.debugDescription).font(.body.monospaced())
            Button("Apply to Swift") {
                #if os(WASI)
                guard work == nil else { return }
                work = Task {
                    do {
                        try Task.checkCancellation()
                        try await commit(change.session, change.reply)
                        guard !Task.isCancelled else { return }
                        stop()
                        message = "Applied one change."
                    } catch { if !Task.isCancelled { fail(error) } }
                }
                #else
                do {
                    try commit(change.session, change.reply)
                    stop()
                    message = "Applied one change to the Swift draft."
                } catch { fail(error) }
                #endif
            }
            .buttonStyle(.borderedProminent)
            .disabled(work != nil)
        }
    }

    private func stop() {
        #if os(WASI)
        if let chosenID {
            if file == nil {
                GuestEditorRuntime.service?.release(id: chosenID)
                self.chosenID = nil
            } else {
                GuestEditorRuntime.service?.cancel(id: chosenID)
            }
        }
        #endif
        timeout?.cancel()
        timeout = nil
        expiring = false
        session?.cancel()
        session = nil
        work?.cancel()
        work = nil
        fields = []
        running = nil
        pending = nil
        input = nil
        message = nil
    }

    private func fail(_ error: Error) {
        #if os(WASI)
        if error as? EditableSource.Failure == .stale {
            file = nil
            stop()
            stale = true
            message = "The project changed. No changes were applied. Reload, then use Open With to review the editor again."
            return
        }
        #endif
        stop()
        message = error.localizedDescription
    }

    #if os(WASI)
    private func reload(_ folder: BrowserFolder) {
        guard stale, !reloading else { return }
        let opening = folder.guestOpening
        reloading = true
        Task {
            defer { reloading = false }
            guard opening == folder.guestOpening, folder.inspecting == site.id,
                  folder.guestEditor?.id == entry.id, folder.saved else { return }
            // Leave the old editor and never discard a local draft. The
            // registration may have disappeared or now name a different editor.
            if !(await folder.select(folder.selected)) {
                message = "Couldn’t reload the saved project. Try again or close this editor."
            }
        }
    }

    private func chooseBrowserFile() {
        guard work == nil else { return }
        file = nil
        stop()
        let id = UUID().uuidString
        guard let service = GuestEditorRuntime.service, service.choose(id: id) else {
            fail(GuestEditorRuntime.Failure.unavailable)
            return
        }
        chosenID = id
        work = Task {
            do {
                let value = try await service.receipt(id: id)
                guard !Task.isCancelled, chosenID == id else { return }
                work = nil
                if value.isEmpty { stop(); return }
                guard let receipt = try? JSONDecoder().decode(GuestEditorArtifact.Receipt.self, from: Data(value.utf8)),
                      (8...33_554_432).contains(receipt.size), receipt.digest.utf8.count == 64
                else { throw GuestEditorRuntime.Failure.file }
                file = ReviewedEditorFile(GuestEditorArtifact(id: id, receipt: receipt))
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }
    #else
    private func load(_ read: @escaping @Sendable () throws -> GuestEditorArtifact) {
        stop()
        file = nil
        work = Task {
            do {
                let result = try await Task.detached { try ReviewedEditorFile(read()) }.value
                guard !Task.isCancelled else { return }
                file = result
                work = nil
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    #endif

    private func launch(_ artifact: GuestEditorArtifact, mode: WasmEditorSession.Mode) {
        guard work == nil, session == nil, file != nil else { return }
        message = nil
        do {
            let grant = try WasmEditorSession(index: index, siteID: site.id, registration: entry.registration,
                                               fields: fields, lifetime: .seconds(120), mode: mode)
            session = grant
            timeout = Task {
                do {
                    try await Task.sleep(until: grant.deadline.advanced(by: .seconds(-30)), clock: .continuous)
                    guard session === grant else { return }
                    expiring = true
                    try await Task.sleep(until: grant.deadline, clock: .continuous)
                } catch { return }
                guard session === grant else { return }
                fail(WasmEditorSession.Failure.expired)
            }
            work = Task {
                do {
                    #if os(WASI)
                    guard let package else { throw EditableSource.Failure.stale }
                    try await package.checkGuestInputs(grant, index: index)
                    #endif
                    try await render(artifact, grant: grant)
                }
                catch { if !Task.isCancelled { fail(error) } }
            }
        } catch { fail(error) }
    }

    private func render(_ artifact: GuestEditorArtifact, grant: WasmEditorSession) async throws {
        let runtime = GuestEditorRuntime(deadline: grant.deadline)
        let controls = try await runtime.start(artifact, snapshot: grant.snapshot())
        guard !Task.isCancelled, session === grant else { return }
        guard .now < grant.deadline else { throw WasmEditorSession.Failure.expired }
        running = Running(runtime: runtime, session: grant, controls: controls)
        work = nil
    }

    private func review(_ grant: WasmEditorSession, reply: Data) throws {
        pending = Pending(session: grant, reply: reply, proposal: try grant.proposal(reply))
        running = nil
        work = nil
    }

    private func send(_ control: GuestEditorControl, to active: Running, fraction: Double? = nil, text: String? = nil) {
        guard work == nil, running?.runtime === active.runtime, let file else { return }
        if case .textField(let id, _, _) = control {
            guard let input, id == input.id, let text,
                  text.utf8.elementsEqual(input.value.utf8) else { return }
        } else if input != nil { return }
        work = Task {
            do {
                let reply = try await active.runtime.activate(control, fraction: fraction, text: text)
                let grant = active.session
                guard !Task.isCancelled, session === grant else { return }
                input = nil
                if grant.mode == .singleAction {
                    try review(grant, reply: reply)
                } else {
                    try grant.stage(reply)
                    if grant.previewCount == WasmEditorSession.actionLimit {
                        try review(grant, reply: grant.finishPreview())
                    } else {
                        try await render(file.artifact, grant: grant)
                    }
                }
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }
}

private extension EditableSource.Field {
    var grantType: String {
        switch kind {
        case .boolean: "Switch"
        case .string: "Text"
        case .integer: "Whole number"
        case .number: "Number"
        }
    }

    var grantValue: String {
        switch kind {
        case .boolean: value == "true" ? "On (true)" : "Off (false)"
        case .string: value.debugDescription
        case .integer, .number: value
        }
    }
}

private struct GuestTextInput {
    let id: String
    let value: String
}

/// A standard native field owns focus and composition. Keep partial text in
/// this view, including overlong input so the author can correct it in place.
private struct GuestTextField: View {
    let id: String
    let title: String
    let initial: String
    @Binding var input: GuestTextInput?
    let submit: (String) -> Void

    private var value: String { input?.id == id ? input?.value ?? initial : initial }
    private var ready: Bool { input?.id == id && WasmEditorSession.acceptsSingleLine(value) }

    private func send() {
        if ready { submit(value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            TextField(title, text: Binding(get: { value }, set: { next in
                guard input == nil || input?.id == id else { return }
                input = next.utf8.elementsEqual(initial.utf8) ? nil : GuestTextInput(id: id, value: next)
            }))
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel(Text(title))
            .onSubmit { send() }
            Text("Return or Send shares this line with the editor. You’ll review changes before applying.")
                .font(.caption).foregroundColor(.secondary)
            if !WasmEditorSession.acceptsSingleLine(value) {
                Text(value.utf8.count > WasmEditorSession.valueByteLimit
                     ? "Shorten the text to fit." : "Use one line without hidden controls.")
                    .font(.caption).foregroundColor(.red)
            }
            HStack {
                Button("Send") { send() }.disabled(!ready)
                    .accessibilityLabel(Text("Send \(title)"))
                Button("Discard") { input = nil }.disabled(input?.id != id)
                    .accessibilityLabel(Text("Discard \(title)"))
                Text("\(value.utf8.count) / \(WasmEditorSession.valueByteLimit) bytes")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

private struct GuestEditorSwatches: View {
    let rows: [[GuestEditorControl.Swatch]]
    let choose: (GuestEditorControl.Swatch) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(rows[row]) { cell in
                        Button { choose(cell) } label: {
                            Rectangle()
                                .fill(Color(red: cell.red, green: cell.green, blue: cell.blue))
                                .aspectRatio(1, contentMode: .fit)
                                .border(Color.secondary.opacity(0.3))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(cell.label))
                    }
                }
            }
        }
    }
}

private struct GuestEditorSlider: View {
    let fraction: Double
    let change: (Double) -> Void
    @State private var value: Double?

    var body: some View {
        Slider(value: Binding(get: { value ?? fraction }, set: { value = $0 }), in: 0...1) { dragging in
            if !dragging, let value { change(value) }
        }
    }
}
#endif
