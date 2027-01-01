#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import Isomer
import Observation
import ShakerMCP
import ShakerWorkspace
import SwiftUI

/// One grant for Shaker. Each selected document gets a separate, revocable
/// attachment to it. A connection by itself has no file or directory access.
@MainActor @Observable
final class DesktopAgentAccess {
    static let shared = DesktopAgentAccess()
    // The old grant covered the draft only. Disk writes need a fresh choice.
    private static let preference = "dev.isomer.shaker.mcp.access.v2"
    private static let previousPreference = "dev.isomer.shaker.mcp.access.v1"
    private(set) var enabled = false
    private(set) var allowsPreview = false
    private(set) var address = ""
    private(set) var message = ""
    private(set) var fileName: String?
    private(set) var generation = UUID()
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var serving: Task<Void, Never>?
    @ObservationIgnored private var bridge: DesktopBridge?
    @ObservationIgnored private var endpoint: DesktopEditorEndpoint?
    @ObservationIgnored private var attachment: UUID?
    @ObservationIgnored private var token = ""

    private init() {}

    func restore() {
        guard !restored else { return }
        restored = true
        if UserDefaults.standard.string(forKey: Self.previousPreference) != nil {
            UserDefaults.standard.removeObject(forKey: Self.previousPreference)
            message = "Shaker now autosaves edits. Allow access again to reconnect your agent."
        }
        switch UserDefaults.standard.string(forKey: Self.preference) {
        case "edit": enable(preview: false)
        case "preview" where LiveEditorAgent.worker != nil: enable(preview: true)
        default: break
        }
    }

    func enable(preview: Bool) {
        guard !enabled, !preview || LiveEditorAgent.worker != nil else { return }
        restored = true
        let listener = DesktopEditorEndpoint(preview: preview)
        let secret = UUID().uuidString + UUID().uuidString
        let server = LoopbackMCP(port: 0, session: AgentSession(desktop: listener))
        let id = UUID()
        token = secret
        endpoint = listener
        message = ""
        allowsPreview = preview
        enabled = true
        generation = id
        serving = Task { [weak self] in
            do {
                try await server.serve(token: secret) { [weak self] port in
                    await self?.listening(port, generation: id)
                }
            } catch { /* A cancelled listener is already disconnected below. */ }
            guard let self, self.generation == id else { return }
            self.stop()
            self.message = "Local MCP stopped. Try enabling it again."
        }
    }

    private func listening(_ port: UInt16, generation id: UUID) {
        guard id == generation, enabled else { return }
        do { bridge = try DesktopBridge(port: port, token: token) }
        catch {
            stop()
            message = "Couldn’t enable local MCP. Check whether another copy of Shaker is running."
            return
        }
        address = "http://127.0.0.1:\(port)/mcp"
        // Only the user's choice persists. A new launch uses fresh credentials.
        UserDefaults.standard.set(allowsPreview ? "preview" : "edit", forKey: Self.preference)
        #if os(Linux)
        // Corelibs defers flushing a preference until process exit. Desktop
        // shells can terminate without running Swift's exit handlers.
        if !UserDefaults.standard.synchronize() {
            message = "MCP is on for this session. Couldn’t save the preference."
        }
        #endif
    }

    func attach(_ editor: EditorConnection, file: URL, screen: EditorScreen?,
                live: DesktopEditorEndpoint.LiveReader? = nil, tools: DesktopEditorEndpoint.ToolReader? = nil) -> UUID? {
        guard file.pathExtension.lowercased() == "swift",
              let id = endpoint?.attach(editor, screen: screen, live: live, tools: tools) else {
            editor.disconnect()
            return nil
        }
        attachment = id
        fileName = file.lastPathComponent
        return id
    }

    func detach(_ id: UUID) {
        guard attachment == id else { return }
        endpoint?.detach(id)
        attachment = nil
        fileName = nil
    }

    func isAttached(_ id: UUID) -> Bool {
        enabled && attachment == id
    }

    var hasDesktopClient: Bool { bridge?.hasClient == true }

    func copyToken() {
        guard enabled && !address.isEmpty else { return }
        Clipboard.string = token
        message = "Token copied. Keep it private."
    }

    // An interrupted listener or a second launch that couldn't acquire the
    // bridge must leave the user's choice (and the other process) alone.
    private func stop() {
        restored = true
        generation = UUID()
        endpoint?.disconnect()
        endpoint = nil
        attachment = nil
        fileName = nil
        serving?.cancel()
        serving = nil
        bridge = nil
        token = ""
        address = ""
        message = ""
        enabled = false
        allowsPreview = false
    }

    func disconnect() {
        stop()
        UserDefaults.standard.removeObject(forKey: Self.preference)
        #if os(Linux)
        if !UserDefaults.standard.synchronize() {
            message = "MCP is off for this session. Check permissions before reopening Shaker."
        }
        #endif
    }
}

struct DesktopAgentSettings: View {
    private let access = DesktopAgentAccess.shared

    var body: some View {
        Section("Local access") {
            if access.enabled {
                LabeledContent("Permission", value: access.allowsPreview ? "Edit and preview" : "Edit")
                Text("Edits are saved to the active file automatically. Shaker never commits to Git.")
                #if os(macOS)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    LabeledContent("Desktop", value: access.hasDesktopClient ? "Connected" : "Waiting for a client")
                }
                #endif
                LabeledContent("Active file", value: access.fileName ?? "No Swift file open")
                Button("Disconnect and Turn Off") { access.disconnect() }
                    .accessibilityIdentifier("mcp-disable")
            } else {
                Text("MCP is off. Allow local apps running as you to read and edit the active Swift file, including unsaved changes. Shaker writes edits to disk automatically. Git commits are up to you.")
                Text("Access follows you when you switch files or projects. It stays on across launches until you disconnect.")
                Button("Allow Editing") { access.enable(preview: false) }
                    .accessibilityIdentifier("mcp-enable")
                if LiveEditorAgent.worker != nil {
                    Button("Allow Editing & Preview") { access.enable(preview: true) }
                        .accessibilityIdentifier("mcp-enable-preview")
                    Text("Preview also lets an agent build and interact with supported SwiftUI screens.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !access.message.isEmpty { Text(verbatim: access.message).font(.footnote) }
        }
        if let path = Bundle.main.executableURL?.path {
            Section("Connect your agent") {
                #if os(macOS)
                Text("In ChatGPT on this Mac, press ⌘, and choose MCP servers → Add server. In any compatible desktop client, name the server Shaker and choose STDIO.")
                #else
                Text("Add a local MCP server named Shaker in your desktop client and choose STDIO.")
                #endif
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: path).font(.system(size: 12, design: .monospaced))
                        .lineLimit(3)
                    Button("Copy Command") { Clipboard.string = path }
                }
                HStack {
                    Text(verbatim: "--mcp").font(.system(size: 12, design: .monospaced))
                    Spacer()
                    Button("Copy Argument") { Clipboard.string = "--mcp" }
                }
                Text("Save and restart the connection in your agent app. Open a Swift file in Shaker and ask your agent to inspect it.")
            }
        }
        if !access.address.isEmpty {
            Section("Local HTTP") {
                Text("For clients that use HTTP, paste the token only in a trusted client’s bearer token field. Keep it out of chat. The address and token change each time Shaker starts.")
                    .font(.footnote)
                Text(verbatim: access.address)
                HStack {
                    Button("Copy URL") { Clipboard.string = access.address }
                    Button("Copy Token") { access.copyToken() }
                }
            }
        }
    }
}

#if os(macOS)
/// This shortcut and the Settings sidebar choose the very same pane.
struct ActiveMCPButton: View {
    private let access = DesktopAgentAccess.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Button { access.disconnect() } label: {
                Label(access.fileName == nil ? "MCP paused" :
                      (access.hasDesktopClient ? "Desktop connected" : "MCP on"), systemImage: "cable.connector")
                    .labelStyle(.titleAndIcon)
            }
            .accessibilityIdentifier("mcp-disconnect")
            .accessibilityLabel("Disconnect MCP")
            .help("Disconnect MCP")
        }
    }
}

public struct MCPSettingsButton: View {
    @Environment(\.openSettings) private var openSettings
    public init() {}
    public var body: some View {
        Button("MCP Setup…") {
            ShakerActions.shared.settingsPane = "mcp"
            openSettings()
        }
        .accessibilityIdentifier("open-mcp-setup")
    }
}
#endif
#endif
