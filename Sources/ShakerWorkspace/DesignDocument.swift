import Foundation
import ShakerEditorDescription
import ShakerMedia

/// A typed, non-executing view of one #Editor factory. Keep the declaration
/// and revisions alongside the model so an old drag cannot cover a new edit.
public struct DesignDocument: Equatable, Sendable {
    public enum Model: Equatable, Sendable {
        case circuit(CircuitDesign)
        case fabrication(FabricationDesign)
        case unsupported(String)

        public var values: [String: String] {
            switch self {
            case .circuit(let board): board.values
            case .fabrication(let part): part.values
            case .unsupported: [:]
            }
        }

        public var exports: [(name: String, data: Data)] {
            switch self {
            case .circuit(let board): board.exports
            case .fabrication(let part): part.exports
            case .unsupported: []
            }
        }
    }

    public let site: EditableSource.Site
    public let registration: EditorRegistration
    public let model: Model
    private let siteRevision: String?
    private let modelRevision: String?

    public static func registration(for site: EditableSource.Site, in config: EditorConfiguration) -> EditorRegistration? {
        config.editors.first { registration in
            guard registration == .circuit || registration == .fabrication,
                  site.editorType == nil || site.editorType == registration.type,
                  case .conforming(let name) = registration.accepts else { return false }
            return site.conformances.contains(name)
        }
    }

    public init?(site: EditableSource.Site, index: EditableSource, configuration: EditorConfiguration) {
        guard let registration = Self.registration(for: site, in: configuration),
              let modelPath = site.modelPath, !site.fields.isEmpty else { return nil }
        self.registration = registration
        self.site = site
        siteRevision = index.revision(at: site.path)
        modelRevision = index.revision(at: modelPath)
        let values = Dictionary(uniqueKeysWithValues: site.fields.map { ($0.name, $0.value) })
        guard site.fields.count == site.propertyNames.count else {
            model = .unsupported("Use literal values for all design fields.")
            return
        }
        if registration == .circuit {
            if let board = CircuitDesign(values: values) { model = .circuit(board) }
            else { model = .unsupported(CircuitDesign.validationMessage(for: values) ?? "Check the board fields.") }
        } else {
            if let part = FabricationDesign(values: values) { model = .fabrication(part) }
            else { model = .unsupported(FabricationDesign.validationMessage(for: values) ?? "Check the part dimensions.") }
        }
    }

    public func archive() throws -> Data {
        let deliverables = model.exports
        guard !deliverables.isEmpty else { throw ProjectExportError.empty }
        return try ProjectExport.zip(Dictionary(uniqueKeysWithValues: deliverables))
    }

    /// A placement drag can change both coordinates. Produce one replacement
    /// of the original draft, without publishing any intermediate geometry.
    public func rewrite(_ next: Model, index: EditableSource, configuration: EditorConfiguration,
                        sources: [String: String], revisions: [String: String] = [:]) throws -> EditableSource.Change? {
        guard let active = index.sites.first(where: { $0.id == site.id }),
              self == Self(site: active, index: index, configuration: configuration)
        else { throw EditableSource.Failure.stale }
        let after = next.values
        guard !after.isEmpty, after.keys == model.values.keys else { throw EditableSource.Failure.unsupported }
        let edits = site.fields.filter { field in
            guard let value = after[field.name] else { return false }
            return !value.utf8.elementsEqual(field.value.utf8)
        }
        guard !edits.isEmpty else { return nil }
        var files = sources
        var snapshot = index
        var replacement: EditableSource.Change?
        for field in edits {
            guard let value = after[field.name] else { throw EditableSource.Failure.invalidValue }
            let change = try snapshot.rewrite(.setOverride(value), site: site.id, field: field.name,
                                              sources: files, revisions: revisions)
            guard change.path == site.path else { throw EditableSource.Failure.stale }
            files[site.path] = change.source
            snapshot = EditableSource(sources: files, revisions: revisions)
            replacement = change
        }
        guard let updated = snapshot.sites.first(where: { $0.id == site.id }),
              let checked = Self(site: updated, index: snapshot, configuration: configuration),
              checked.model == next,
              edits.allSatisfy({ edit in updated.fields.contains {
                  $0.name == edit.name && $0.overrideValue?.utf8.elementsEqual(after[edit.name, default: ""].utf8) == true
              } })
        else { throw EditableSource.Failure.invalidValue }
        return replacement
    }
}
