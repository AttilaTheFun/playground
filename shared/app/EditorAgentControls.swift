#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import Isomer
import Observation
import ShakerMCP
import ShakerWorkspace
import SwiftUI

@MainActor @Observable
private final class PreviewReviewStore {
    static let shared = PreviewReviewStore()
    private static let key = "dev.isomer.shaker.mcp.pendingReview.v1"
    private(set) var pending = PreviewReview(paths: UserDefaults.standard.stringArray(forKey: PreviewReviewStore.key) ?? [])

    func set(_ file: URL, required: Bool) {
        let changed = pending.contains(file) != required
        guard required || changed else { return }
        pending.set(file, required: required)
        if changed { persist() }
    }

    func approve(_ request: PreviewReview, compiled: [URL]) -> Bool {
        guard let next = pending.approving(request, compiled: compiled) else { return false }
        if !request.isEmpty {
            pending = next
            persist()
        }
        return true
    }

    private func persist() {
        UserDefaults.standard.set(pending.paths, forKey: Self.key)
        // Record the review before the editor can autosave the new source.
        _ = UserDefaults.standard.synchronize()
    }
}

@MainActor @Observable
final class LiveEditorAgent {
    private(set) var document = UUID()

    // This belongs to the editor, not the current MCP attachment. Changing
    // files, stopping a preview or disconnecting cannot authorize a draft
    // written by an edit-only client.
    // An edit-only change can now outlive its window. Keep the review
    // requirement across a disconnect, project switch, or app relaunch.
    // Linux opens the review in a fresh process without a live editor.
    static var savedReview: PreviewReview { PreviewReviewStore.shared.pending }
    var pendingReview: PreviewReview { Self.savedReview }
    func needsReview(_ file: URL) -> Bool { pendingReview.contains(file) }
    func approve(_ file: URL) { PreviewReviewStore.shared.set(file, required: false) }
    func approve(_ request: PreviewReview, compiled: [URL]) -> Bool {
        PreviewReviewStore.shared.approve(request, compiled: compiled)
    }
    @ObservationIgnored private var attachment: UUID?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var focusedFile: URL?
    @ObservationIgnored private var focusedLive: ObjectIdentifier?
    @ObservationIgnored private var focusedSource = false

    // Re-enter this exact app before SwiftUI starts. Never launch a worker
    // from the user's project or a path supplied by an agent.
    #if canImport(ShakerPreviewWorker)
    static let worker = Bundle.main.executableURL
    #else
    static let worker: URL? = nil
    #endif

    private(set) var current: EditorScreen.Preview?
    private(set) var diagnostic = ""
    @ObservationIgnored private var screen: EditorScreen?
    @ObservationIgnored private var human: EditorConnection?

    private func prepare(file: URL, draft: Binding<SourceDraft>) {
        guard let worker = Self.worker, screen == nil else { return }
        human = EditorConnection(file: file, read: { draft.wrappedValue }, write: { draft.wrappedValue = $0 })
        screen = EditorScreen(executable: worker) { [weak self] view in
            self?.current = view
            self?.diagnostic = ""
        }
    }

    func run(file: URL, draft: Binding<SourceDraft>) {
        prepare(file: file, draft: draft)
        guard let screen, let human else { return }
        let revision = draft.wrappedValue.revision
        Task {
            do { _ = try await screen.run(human, revision: revision) }
            catch { if self.human === human { diagnostic = String(describing: error) } }
        }
    }

    func tap(_ id: String, preview: String) {
        guard let screen, let human else { return }
        Task {
            do { _ = try await screen.tap(human, preview: preview, id: id) }
            catch { if self.human === human { diagnostic = String(describing: error) } }
        }
    }

    func focus(_ id: UUID, file: URL, draft: Binding<SourceDraft>, isSource: Bool,
               live: LiveFunctionEditor?, tools: DesktopEditorEndpoint.ToolReader?) {
        let access = DesktopAgentAccess.shared
        guard access.enabled else { return }
        // Repeated view appearances must not invalidate an agent's in-flight
        // revision. A file switch or a new grant always gets a fresh attachment.
        if owner == id, focusedFile == file, focusedSource == isSource,
           focusedLive == live.map(ObjectIdentifier.init), let attachment, access.isAttached(attachment) { return }
        // The endpoint treats another attachment of the same connection as
        // a refocus. Resolve the optional preview before creating the grant.
        // Changing permissions starts a new listener and a new connection.
        if access.allowsPreview && isSource { prepare(file: file, draft: draft) }
        let mayPreview = access.allowsPreview
        let editor = EditorConnection(file: file, read: { draft.wrappedValue }, write: { next in
            if !mayPreview && next.revision != draft.wrappedValue.revision {
                PreviewReviewStore.shared.set(file, required: true)
            }
            draft.wrappedValue = next
        })
        let reader = access.allowsPreview ? live?.reader() : nil
        attachment = access.attach(editor, file: file, screen: isSource ? screen : nil, live: reader, tools: tools)
        owner = id
        focusedFile = file
        focusedLive = live.map(ObjectIdentifier.init)
        focusedSource = isSource
    }

    func blur(_ id: UUID) {
        guard owner == id else { return }
        if let attachment { DesktopAgentAccess.shared.detach(attachment) }
        attachment = nil
        owner = nil
        focusedFile = nil
        focusedLive = nil
    }

    func stop() {
        if let owner { blur(owner) }
        human?.disconnect()
        human = nil
        screen = nil
        current = nil
        diagnostic = ""
        document = UUID()
    }
}

struct EditorAgentControls: View {
    let agent: LiveEditorAgent
    @Binding var draft: SourceDraft
    let history: (Bool) -> Void
    let canUndo, canRedo: Bool
    let file: URL
    let available: Bool
    let isSource: Bool
    let live: LiveFunctionEditor?
    var tools: DesktopEditorEndpoint.ToolReader? = nil
    private let access = DesktopAgentAccess.shared
    private var supportsPreview: Bool { isSource && LiveEditorAgent.worker != nil }
    @State private var owner = UUID()
    #if os(Linux)
    @State private var confirming = false
    #endif

    private func sync() {
        if available && access.enabled {
            agent.focus(owner, file: file, draft: $draft, isSource: isSource, live: live, tools: { tools?() ?? [] })
        } else {
            agent.blur(owner)
        }
    }

    @ViewBuilder private var controls: some View {
        #if os(macOS)
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
        #else
        HStack {
            Button("Undo") { history(false) }.disabled(!canUndo)
            Button("Redo") { history(true) }.disabled(!canRedo)
            if supportsPreview {
                Button("FTLS Preview") { agent.run(file: file, draft: $draft) }.disabled(!available)
            }
            Spacer()
            if access.enabled {
                Button("Copy URL") { Clipboard.string = access.address }.disabled(access.address.isEmpty)
                Button("Copy Token") { access.copyToken() }.disabled(access.address.isEmpty)
            } else {
                Button("MCP Setup") { confirming = true }
            }
            if access.enabled {
                Button("Disconnect") { access.disconnect() }
                    .accessibilityIdentifier("mcp-disconnect")
            }
        }
        #endif
    }

    #if os(macOS)
    private struct Attachment: Equatable {
        let generation, document: UUID
        let file: URL
        let available, isSource: Bool
        let live: ObjectIdentifier?
    }

    private var attachment: Attachment {
        Attachment(generation: access.generation, document: agent.document, file: file,
                   available: available, isSource: isSource, live: live.map(ObjectIdentifier.init))
    }
    #endif

    var body: some View {
        controls
        #if os(macOS)
        // Use the new view's inputs for the attachment. The older one-argument
        // onChange can capture the view from before Start Live Preview.
        .onChange(of: attachment, initial: true) { _, _ in sync() }
        #else
        .onAppear { sync() }
        .onChange(of: access.generation) { _ in sync() }
        .onChange(of: available) { _ in sync() }
        .onChange(of: isSource) { _ in sync() }
        .onChange(of: live.map(ObjectIdentifier.init)) { _ in sync() }
        .onChange(of: agent.document) { _ in sync() }
        #endif
        .onDisappear { agent.blur(owner) }
        #if os(Linux)
        if confirming && !access.enabled {
            Text("Local apps running as you can read and edit the active Swift file. Shaker saves edits to disk automatically. Access follows file switches and stays on across launches until you disconnect.")
                .font(.footnote)
            HStack {
                Button("Cancel") { confirming = false }
                Button("Allow Editing") {
                    confirming = false
                    access.enable(preview: false)
                }
                if LiveEditorAgent.worker != nil {
                    Button("Allow Editing & Preview") {
                        confirming = false
                        access.enable(preview: true)
                    }
                }
            }
        }
        if access.enabled {
            Text(verbatim: access.address.isEmpty ? "Starting local MCP…" :
                 (access.fileName == nil ? "MCP paused · " : "MCP on · ") + access.address).font(.footnote)
        }
        if !access.message.isEmpty { Text(verbatim: access.message).font(.footnote) }
        #endif
        if !agent.diagnostic.isEmpty {
            Text(verbatim: agent.diagnostic).font(.footnote).lineLimit(2)
        }
        #if os(Linux)
        if agent.current != nil {
            EditorPreview(agent: agent, revision: draft.revision).frame(height: 154)
        }
        #endif
    }
}

struct EditorPreview: View {
    let agent: LiveEditorAgent
    let revision: String

    var body: some View {
        if let active = agent.current {
            let frame = active.screen
            VStack(spacing: 4) {
                Text(verbatim: (active.revision == revision ? "FTLS" : "Previous build")
                     + " · " + (frame.title ?? frame.screen)).font(.headline)
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(frame.labels.indices), id: \.self) { i in
                            Text(verbatim: frame.labels[i])
                        }
                        ForEach(frame.buttons, id: \.id) { button in
                            Button { agent.tap(button.id, preview: active.preview) } label: {
                                Text(verbatim: button.label)
                            }
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
            #if os(macOS)
            .buttonStyle(.borderedProminent)
            #endif
        } else {
            #if os(macOS)
            ContentUnavailableView("No Preview", systemImage: "play.rectangle",
                description: Text("Select a SwiftUI screen and choose FTLS Preview."))
            #endif
        }
    }
}

#endif
