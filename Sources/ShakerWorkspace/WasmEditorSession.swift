import Foundation
import ShakerEditorDescription

/// One host-authorized edit against one previously indexed Swift draft. The
/// guest receives a nonce and literal values. Paths, revisions, the model's
/// other properties and the ability to choose a site stay on the host.
@MainActor public final class WasmEditorSession {
    /// A preview allows multiple actions on one field, with one final review
    /// and one source operation. Each action still uses a fresh interpreter.
    public enum Mode: Sendable { case singleAction, preview }
    public static let actionLimit = 32
    public nonisolated static let valueByteLimit = 4_096

    /// Check completed input only. Do not truncate a Unicode character or
    /// send intermediate keyboard compositions to an editor.
    public nonisolated static func acceptsSingleLine(_ text: String) -> Bool {
        text.utf8.count <= valueByteLimit && EditableSource.isSingleLine(text)
    }

    public enum Failure: LocalizedError, Equatable, Sendable {
        case unknownEditor, invalidFields, tooLarge, malformed, expired, wrongGeneration, consumed
        case needsOneField, noChanges, reviewRequired
        public var errorDescription: String? {
            switch self {
            case .unknownEditor: "The editor does not match this declaration."
            case .invalidFields: "Choose up to 32 editable fields with values under 4 KiB each."
            case .tooLarge: "The editor message exceeds its size limit."
            case .malformed: "The editor returned an invalid change."
            case .expired: "Time ran out. No changes were applied."
            case .wrongGeneration, .consumed: "This edit session has ended. Review the editor again."
            case .needsOneField: "Select one value to preview changes."
            case .noChanges: "The value is unchanged. Nothing to apply."
            case .reviewRequired: "Review the preview before applying it."
            }
        }
    }

    public struct Proposal: Equatable, Sendable {
        public let field: String
        public let previous: String
        public let value: String
    }

    private struct Snapshot: Encodable {
        let generation: String
        let fields: [String: String]
    }

    private let index: EditableSource
    public let siteID: String
    public let registrationID: String
    private let previewField: EditableSource.Field?
    private var grant: Snapshot
    private var staged: (reply: Data, proposal: Proposal)?
    private var sealed = false
    private var used = false
    public let mode: Mode
    public let deadline: ContinuousClock.Instant
    public private(set) var previewCount = 0
    public var hasChanges: Bool { staged != nil && !used && .now < deadline }

    public init(index: EditableSource, siteID: String, registration: EditorRegistration,
                fields: Set<String>, lifetime: Duration = .seconds(60), mode: Mode = .singleAction) throws {
        guard let site = index.sites.first(where: { $0.id == siteID }),
              GuestEditorCatalog.accepts(registration, site)
        else { throw Failure.unknownEditor }
        guard (1...32).contains(fields.count),
              lifetime > .zero, lifetime <= .seconds(300) else { throw Failure.invalidFields }
        guard mode != .preview || fields.count == 1 else { throw Failure.needsOneField }
        let values = site.fields.filter { fields.contains($0.name) }
        guard values.count == fields.count,
              values.allSatisfy({ $0.name.utf8.count <= 128 && $0.value.utf8.count <= Self.valueByteLimit })
        else { throw Failure.invalidFields }
        self.index = index
        self.mode = mode
        previewField = mode == .preview ? values.first : nil
        self.siteID = siteID
        registrationID = registration.id
        grant = Snapshot(generation: UUID().uuidString,
                         fields: Dictionary(uniqueKeysWithValues: values.map { ($0.name, $0.value) }))
        deadline = .now + lifetime
    }

    public func snapshot() throws -> Data {
        try checkLifetime()
        guard !sealed, previewCount < Self.actionLimit else { throw Failure.consumed }
        let data = try JSONEncoder().encode(grant)
        guard data.count <= 65_536 else { throw Failure.tooLarge }
        return data
    }

    /// Accept a single action locally. Only the new value of the reviewed
    /// field goes to the next interpreter. The original deadline stays fixed.
    public func stage(_ reply: Data) throws {
        try checkLifetime()
        guard let field = previewField, !sealed, previewCount < Self.actionLimit else { throw Failure.consumed }
        let candidate = try parse(reply)
        _ = try EditableSource.encode(candidate.value, for: field)
        let next = Snapshot(generation: UUID().uuidString, fields: [field.name: candidate.value])
        try checkLifetime()
        grant = next
        previewCount += 1
        staged = candidate.value.utf8.elementsEqual(field.value.utf8) ? nil
            : (reply, Proposal(field: field.name, previous: field.value, value: candidate.value))
    }

    /// Stop accepting actions. Pass the returned bytes to proposal for review
    /// and, only after approval, to rewrite. Earlier replies cannot be used.
    public func finishPreview() throws -> Data {
        try checkLifetime()
        guard mode == .preview, !sealed else { throw Failure.consumed }
        guard let staged else { throw Failure.noChanges }
        sealed = true
        return staged.reply
    }

    public func cancel() {
        used = true
        staged = nil
        grant = Snapshot(generation: "", fields: [:])
    }

    /// Show the field and both values before requesting approval. The actual
    /// source operation also checks the site's type, range and live revisions.
    public func proposal(_ reply: Data) throws -> Proposal {
        try checkLifetime()
        if mode == .preview {
            guard sealed, let staged else { throw Failure.reviewRequired }
            guard staged.reply == reply else { throw Failure.wrongGeneration }
            return staged.proposal
        }
        return try parse(reply)
    }

    private func parse(_ reply: Data) throws -> Proposal {
        guard reply.count <= 16_384 else { throw Failure.tooLarge }
        guard let message = try? JSONDecoder().decode([String: String].self, from: reply),
              message.count == 3, let generation = message["generation"],
              let field = message["field"], let value = message["value"],
              field.utf8.count <= 128, value.utf8.count <= Self.valueByteLimit else { throw Failure.malformed }
        guard grant.generation == generation else { throw Failure.wrongGeneration }
        guard let previous = grant.fields[field] else { throw Failure.invalidFields }
        return Proposal(field: field, previous: previous, value: value)
    }

    /// Validate every reply as untrusted input. The caller uses the returned
    /// revision in the same compare-and-replace path as a native inspector.
    public func rewrite(_ reply: Data, sources: [String: String],
                        revisions: [String: String] = [:]) throws -> EditableSource.Change {
        let candidate = try proposal(reply)
        let change = try index.rewrite(.setOverride(candidate.value), site: siteID, field: candidate.field,
                                       sources: sources, revisions: revisions)
        try checkLifetime()
        cancel()
        return change
    }

    private func checkLifetime() throws {
        guard ContinuousClock.now < deadline else { cancel(); throw Failure.expired }
        guard !used else { throw Failure.consumed }
    }
}
