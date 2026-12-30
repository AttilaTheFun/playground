#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import Isomer
import Observation
import ShakerMCP
import ShakerWorkspace
import SwiftUI

@MainActor @Observable
final class LiveEditorAgent {
    private(set) var address = ""
    private(set) var message = ""
    private(set) var active = false
    @ObservationIgnored private var connection: EditorConnection?
    @ObservationIgnored private var serving: Task<Void, Never>?
    @ObservationIgnored private var token = ""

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

    func start(file: URL, draft: Binding<SourceDraft>, preview: Bool) {
        disconnect()
        if preview { prepare(file: file, draft: draft) }
        let access = EditorConnection(file: file, read: { draft.wrappedValue }, write: { draft.wrappedValue = $0 })
        let secret = UUID().uuidString + UUID().uuidString
        let server = LoopbackMCP(port: 0, session: AgentSession(editor: access, screen: preview ? screen : nil))
        token = secret
        connection = access
        active = true
        serving = Task { [weak self] in
            do {
                try await server.serve(token: secret) { [weak self] port in
                    await self?.listening(port, for: access)
                }
            } catch {
                guard let self, self.connection === access else { return }
                self.disconnect()
                self.message = "Couldn’t start local MCP. Try connecting again."
            }
        }
    }

    private func listening(_ port: UInt16, for access: EditorConnection) {
        guard connection === access else { return }
        address = "http://127.0.0.1:\(port)/mcp"
    }

    func copyToken() {
        guard active && !address.isEmpty else { return }
        Clipboard.string = token
        message = "Token copied. Keep it private."
    }

    func stop() {
        disconnect()
        human?.disconnect()
        human = nil
        screen = nil
        current = nil
        diagnostic = ""
    }

    func disconnect() {
        connection?.disconnect()
        connection = nil
        serving?.cancel()
        serving = nil
        token = ""
        address = ""
        message = ""
        active = false
    }
}

struct EditorAgentControls: View {
    let agent: LiveEditorAgent
    @Binding var draft: SourceDraft
    let file: URL
    let available: Bool
    let isSource: Bool
    private var supportsPreview: Bool { isSource && LiveEditorAgent.worker != nil }
    @State private var confirming = false

    var body: some View {
        HStack {
            Button("Undo") { draft.undo() }.disabled(!draft.canUndo)
            Button("Redo") { draft.redo() }.disabled(!draft.canRedo)
            if supportsPreview {
                Button("FTLS Preview") { agent.run(file: file, draft: $draft) }.disabled(!available)
            }
            Spacer()
            if agent.active {
                if !agent.address.isEmpty {
                    Button("Copy URL") { Clipboard.string = agent.address }
                    Button("Copy Token") { agent.copyToken() }
                }
                Button("Disconnect") { agent.disconnect() }
            } else {
                Button("Connect Agent") { confirming = true }.disabled(!available)
            }
        }
        if confirming && !agent.active {
            Text("A local MCP client with the token can read and change the open Swift file, including unsaved edits. You control Save. Closing the file disconnects the client.")
                .font(.footnote)
            HStack {
                Button("Cancel") { confirming = false }
                Button("Allow Editing") {
                    confirming = false
                    agent.start(file: file, draft: $draft, preview: false)
                }.disabled(!available)
                if supportsPreview {
                    Button("Allow Editing & Preview") {
                        confirming = false
                        agent.start(file: file, draft: $draft, preview: true)
                    }.disabled(!available)
                }
            }
        }
        if agent.active {
            Text(verbatim: agent.address.isEmpty ? "Starting local MCP…" : "MCP · " + agent.address).font(.footnote)
        }
        if !agent.message.isEmpty { Text(verbatim: agent.message).font(.footnote) }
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
