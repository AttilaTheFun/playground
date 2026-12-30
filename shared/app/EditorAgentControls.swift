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
    @ObservationIgnored private var bridge: DesktopBridge?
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
        do { bridge = try DesktopBridge(port: port, token: token) }
        catch { message = "Couldn’t enable the desktop command. Check for another active Shaker window." }
        address = "http://127.0.0.1:\(port)/mcp"
    }

    var hasDesktopClient: Bool { bridge?.hasClient == true }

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
        bridge = nil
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
    @Binding var invited: Bool
    private var supportsPreview: Bool { isSource && LiveEditorAgent.worker != nil }
    @State private var confirming = false
    #if os(macOS)
    @State private var instructions = false
    @State private var invitationBlocked = false
    #endif

    #if os(macOS)
    private func presentInvitation() {
        guard invited else { return }
        invited = false
        invitationBlocked = !available && !agent.active
        if agent.active {
            instructions = !agent.address.isEmpty
        } else if available {
            confirming = true
        }
    }
    #endif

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
                    #if os(macOS)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(agent.hasDesktopClient ? "Desktop connected" : "Waiting for desktop")
                            .foregroundStyle(.secondary)
                    }
                    Button("Agent Setup") { instructions = true }
                        .sheet(isPresented: $instructions) { AgentSetup(agent: agent) }
                    #else
                    Button("Copy URL") { Clipboard.string = agent.address }
                    Button("Copy Token") { agent.copyToken() }
                    #endif
                }
                Button("Disconnect") { agent.disconnect() }
            } else {
                Button("Connect Agent") { confirming = true }.disabled(!available)
            }
        }
        #if os(macOS)
        .onAppear { presentInvitation() }
        .onChange(of: invited) { _ in presentInvitation() }
        .onChange(of: available) { _, ready in if ready { invitationBlocked = false } }
        .onChange(of: agent.address) { _, address in instructions = !address.isEmpty }
        #endif
        #if os(macOS)
        if invitationBlocked {
            Text("Finish the build or resolve the file issue, then choose Connect Agent again.")
                .font(.footnote)
        }
        #endif
        if confirming && !agent.active {
            Text("Local apps running as you can read and change this Swift file, including unsaved edits. You control Save. Switching files disconnects the agent.")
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
        #if os(Linux)
        if agent.active {
            Text(verbatim: agent.address.isEmpty ? "Starting local MCP…" : "MCP · " + agent.address).font(.footnote)
        }
        #endif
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
private struct AgentSetup: View {
    let agent: LiveEditorAgent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect an Agent").font(.title2.bold())
            Text("Switch to the ChatGPT Mac app (⌘Tab). In ChatGPT, press ⌘, and choose MCP servers → Add server. Name it Shaker and choose STDIO.")
            if let path = Bundle.main.executableURL?.path {
                Text("Command").font(.headline)
                HStack {
                    Text(verbatim: path).font(.body.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Copy Command") { Clipboard.string = path }
                }
                Text("Argument").font(.headline)
                HStack {
                    Text(verbatim: "--mcp").font(.body.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Copy Argument") { Clipboard.string = "--mcp" }
                }
                Text("If there’s only one command field, add a space and --mcp after the command. Save, then select Restart. Type /mcp in ChatGPT to check the connection.")
            }
            DisclosureGroup("Other apps using local HTTP") {
                HStack {
                    Text(verbatim: agent.address).textSelection(.enabled)
                    Button("Copy URL") { Clipboard.string = agent.address }
                    Button("Copy Token") { agent.copyToken() }
                }
                Text("Use the token only in a trusted client’s bearer token field. Keep it out of chat.")
                if !agent.message.isEmpty { Text(verbatim: agent.message) }
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(agent.hasDesktopClient ? "Desktop connected" : "Waiting for desktop")
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 510)
    }
}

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
