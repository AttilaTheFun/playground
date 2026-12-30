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

    func start(file: URL, draft: Binding<SourceDraft>) {
        stop()
        let access = EditorConnection(file: file, read: { draft.wrappedValue }, write: { draft.wrappedValue = $0 })
        let secret = UUID().uuidString + UUID().uuidString
        let server = LoopbackMCP(port: 0, session: AgentSession(editor: access))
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
                self.stop()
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
    @State private var confirming = false

    var body: some View {
        HStack {
            Button("Undo") { draft.undo() }.disabled(!draft.canUndo)
            Button("Redo") { draft.redo() }.disabled(!draft.canRedo)
            Spacer()
            if agent.active {
                if !agent.address.isEmpty {
                    Button("Copy URL") { Clipboard.string = agent.address }
                    Button("Copy Token") { agent.copyToken() }
                }
                Button("Disconnect") { agent.stop() }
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
                    agent.start(file: file, draft: $draft)
                }.disabled(!available)
            }
        }
        if agent.active {
            Text(verbatim: agent.address.isEmpty ? "Starting local MCP…" : "MCP · " + agent.address).font(.footnote)
        }
        if !agent.message.isEmpty { Text(verbatim: agent.message).font(.footnote) }
    }
}
#endif
