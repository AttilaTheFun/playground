#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import Isomer
import Observation
import ShakerMCP
import ShakerWorkspace
import SwiftUI

@MainActor @Observable
final class LiveEditorAgent {
    private(set) var document = UUID()
    @ObservationIgnored private var attachment: UUID?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var focusedFile: URL?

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

    func focus(_ id: UUID, file: URL, draft: Binding<SourceDraft>, isSource: Bool) {
        let access = DesktopAgentAccess.shared
        guard access.enabled else { return }
        // Repeated view appearances must not invalidate an agent's in-flight
        // revision. A file switch or a new grant always gets a fresh attachment.
        if owner == id, focusedFile == file, let attachment, access.isAttached(attachment) { return }
        // The endpoint treats another attachment of the same connection as
        // a refocus. Resolve the optional preview before creating the grant.
        // Changing permissions starts a new listener and a new connection.
        if access.allowsPreview && isSource { prepare(file: file, draft: draft) }
        let editor = EditorConnection(file: file, read: { draft.wrappedValue }, write: { draft.wrappedValue = $0 })
        attachment = access.attach(editor, file: file, screen: isSource ? screen : nil)
        owner = id
        focusedFile = file
    }

    func blur(_ id: UUID) {
        guard owner == id else { return }
        if let attachment { DesktopAgentAccess.shared.detach(attachment) }
        attachment = nil
        owner = nil
        focusedFile = nil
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
    let file: URL
    let available: Bool
    let isSource: Bool
    private let access = DesktopAgentAccess.shared
    private var supportsPreview: Bool { isSource && LiveEditorAgent.worker != nil }
    @State private var owner = UUID()
    #if os(Linux)
    @State private var confirming = false
    #endif

    private func sync() {
        if available && access.enabled {
            agent.focus(owner, file: file, draft: $draft, isSource: isSource)
        } else {
            agent.blur(owner)
        }
    }

    var body: some View {
        HStack {
            Button("Undo") { draft.undo() }.disabled(!draft.canUndo)
            Button("Redo") { draft.redo() }.disabled(!draft.canRedo)
            if supportsPreview {
                Button("FTLS Preview") { agent.run(file: file, draft: $draft) }.disabled(!available)
            }
            Spacer()
            #if os(macOS)
            if access.enabled {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(access.fileName == nil ? "MCP paused" :
                         (access.hasDesktopClient ? "Desktop connected" : "MCP on"))
                        .foregroundStyle(.secondary)
                }
            }
            MCPSettingsButton()
            #else
            if access.enabled {
                Button("Copy URL") { Clipboard.string = access.address }.disabled(access.address.isEmpty)
                Button("Copy Token") { access.copyToken() }.disabled(access.address.isEmpty)
            } else {
                Button("MCP Setup") { confirming = true }
            }
            #endif
            if access.enabled {
                Button("Disconnect") { access.disconnect() }
                    .accessibilityIdentifier("mcp-disconnect")
            }
        }
        .onAppear { sync() }
        .onChange(of: access.generation) { _ in sync() }
        .onChange(of: available) { _ in sync() }
        .onChange(of: agent.document) { _ in sync() }
        .onDisappear { agent.blur(owner) }
        #if os(Linux)
        if confirming && !access.enabled {
            Text("Local apps running as you can read and edit the active Swift file, including unsaved changes. Access follows file switches and stays on across launches until you disconnect. You control Save.")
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

#if os(macOS)
struct EditorInspector: View {
    let agent: LiveEditorAgent

    private func display(_ value: ScreenValue) -> String {
        switch value {
        case .integer(let number): return String(number)
        case .boolean(let flag): return String(flag)
        }
    }

    var body: some View {
        if let frame = agent.current?.screen {
            Form {
                Section("Screen") {
                    Text(verbatim: frame.screen)
                    LabeledContent("Wasm", value: ByteCountFormatter.string(fromByteCount: Int64(frame.wasmBytes), countStyle: .file))
                }
                if !frame.state.isEmpty {
                    Section("State") {
                        ForEach(frame.state.keys.sorted(), id: \.self) { key in
                            if let value = frame.state[key] {
                                LabeledContent { Text(verbatim: display(value)) } label: { Text(verbatim: key) }
                            }
                        }
                    }
                }
                Section("Text") {
                    ForEach(Array(frame.labels.indices), id: \.self) { index in
                        Text(verbatim: frame.labels[index])
                    }
                }
                Section("Buttons") {
                    ForEach(frame.buttons, id: \.id) { button in
                        Label { Text(verbatim: button.label) } icon: { Image(systemName: "hand.tap") }
                    }
                }
            }.formStyle(.grouped)
        } else {
            ContentUnavailableView("No Screen", systemImage: "sidebar.right")
        }
    }
}
#endif
#endif
