import Foundation
import IsomerFFI
import ShakerEditorDescription

extension BrowserFolder {
    /// Recheck the reviewed Swift files just before sharing a fresh grant.
    /// Another tab may have removed the registration or changed a value.
    /// Apply still checks all inputs in the same transaction as its write.
    @MainActor func checkGuestInputs(_ grant: WasmEditorSession, index: EditableSource) async throws {
        guard saved, !writingContent, let content, content.index == index,
              guestEditor?.id == grant.registrationID, inspecting == grant.siteID else {
            throw EditableSource.Failure.stale
        }
        let request = revision, editor = guestOpening
        let slots = Array(content.files.keys)
        let values = try await read(slots)
        try Task.checkCancellation()
        guard revision == request, guestOpening == editor, saved, !writingContent,
              content.matches(Dictionary(uniqueKeysWithValues: zip(slots, values))) else {
            throw EditableSource.Failure.stale
        }
    }
}

@ExportedEnum
public enum BrowserGuestKey: String { case guestHost }

/// Only the editor shell receives this service. A guest never gets a file,
/// a project identity, a dependency provider or another guest's token.
@ExportedInterface(namespace: "shaker_web")
public protocol BrowserGuestService {
    func choose(id: String) -> Bool
    func receipt(id: String) async throws -> String
    func open(id: String, token: String, snapshot: String, milliseconds: Int32) async throws -> String
    func activate(token: String, id: String, value: String) async throws -> String
    func tool(token: String, module: String, input: String, milliseconds: Int32) async throws -> String
    func cancelTool(token: String)
    func cancel(id: String)
    func release(id: String)
}

/// Every operation runs on a separate worker. Canceling a task interrupts
/// even an unresponsive provider without closing the active editor.
@MainActor enum BrowserToolRuntime {
    static func invoke(module: Data, input: Data) async throws -> Data {
        guard let service = GuestEditorRuntime.service else { throw ToolModule.Failure.unavailable }
        let token = UUID().uuidString
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = try await service.tool(token: token, module: module.base64EncodedString(),
                                                input: input.base64EncodedString(), milliseconds: 10_000)
            try Task.checkCancellation()
            if result == "!timeout" { throw ToolModule.Failure.timedOut }
            guard !result.isEmpty, result.utf8.count <= 4 * ((ToolMessage.limit + 2) / 3),
                  let data = Data(base64Encoded: result), data.count <= ToolMessage.limit else {
                throw ToolModule.Failure.refused
            }
            return data
        } onCancel: {
            Task { @MainActor in GuestEditorRuntime.service?.cancelTool(token: token) }
        }
    }
}

/// The reviewed bytes stay in the picker service. A one-file receipt is
/// valid only while the person has this exact editor open.
struct GuestEditorArtifact {
    struct Receipt: Decodable {
        let name: String
        let size: Int
        let digest: String
    }
    let id: String
    let receipt: Receipt
    var name: String { receipt.name }
}

@MainActor final class GuestEditorRuntime {
    enum Failure: LocalizedError {
        case unavailable, file, stopped
        var errorDescription: String? {
            switch self {
            case .unavailable: "This browser cannot open an editor worker."
            case .file: "Choose a WebAssembly file up to 32 MiB."
            case .stopped: "The editor stopped or exceeded its limits. No changes were applied."
            }
        }
    }

    static let service: (any BrowserGuestService)? = {
        (dependencies[BrowserGuestKey.guestHost] as? () -> any BrowserGuestService)?()
            ?? dependencies[BrowserGuestKey.guestHost] as? any BrowserGuestService
    }()

    private let deadline: ContinuousClock.Instant
    private let token = UUID().uuidString
    private var panel = [GuestEditorControl]()

    init(deadline: ContinuousClock.Instant) { self.deadline = deadline }

    private func remaining() throws -> Int32 {
        try Task.checkCancellation()
        let duration = ContinuousClock.now.duration(to: deadline).components
        let ms = duration.seconds * 1_000 + duration.attoseconds / 1_000_000_000_000_000
        guard ms > 0 else { throw WasmEditorSession.Failure.expired }
        return Int32(min(ms, 120_000))
    }

    func start(_ artifact: GuestEditorArtifact, snapshot: Data) async throws -> [GuestEditorControl] {
        guard let service = Self.service else { throw Failure.unavailable }
        let result = try await service.open(id: artifact.id, token: token, snapshot: snapshot.base64EncodedString(),
                                            milliseconds: remaining())
        _ = try remaining()
        if result == "!declined" { throw GuestEditorFault.declined }
        guard !result.isEmpty, let bytes = Data(base64Encoded: result), bytes.count <= 65_536 else { throw Failure.stopped }
        panel = try GuestEditorControl.panel(Array(bytes))
        return panel
    }

    func activate(_ control: GuestEditorControl, fraction: Double?, text: String?) async throws -> Data {
        guard let service = Self.service, panel.contains(where: { $0.allows(control) }) else {
            throw GuestEditorFault.badTree
        }
        panel = []
        _ = try remaining()
        let action = try control.event(fraction: fraction, text: text)
        let result = try await service.activate(token: token, id: action.id, value: action.value)
        _ = try remaining()
        if result == "unchanged" { throw GuestEditorFault.noChange }
        guard !result.isEmpty, let bytes = Data(base64Encoded: result), bytes.count <= 16_384 else { throw Failure.stopped }
        return bytes
    }
}
