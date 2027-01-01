import ShakerEditorDescription

/// Literal registrations and exact inventory lookups only. Discovery does not
/// read a module or enumerate sibling, dependency or package cache directories.
public struct GuestEditorCatalog: Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public var id: String { registration.id }
        public let registration: EditorRegistration
        public let artifactPath: String?
    }

    public let entries: [Entry]

    public init(configuration: EditorConfiguration, resourcePaths: Set<String> = []) {
        var seen = Set<String>()
        entries = configuration.editors.prefix(64).compactMap { registration in
            guard registration.product != "Shaker", registration.accepts != .source,
                  Self.identifier(registration.product), Self.identifier(registration.type, qualified: true),
                  seen.insert(registration.id).inserted else { return nil }
            let path = "Resources/\(registration.product)/\(registration.type).wasm"
            let available = resourcePaths.contains(path)
            return Entry(registration: registration, artifactPath: available ? path : nil)
        }
    }

    public func matching(_ site: EditableSource.Site) -> [Entry] {
        entries.filter { Self.accepts($0.registration, site) }
    }

    static func accepts(_ registration: EditorRegistration, _ site: EditableSource.Site) -> Bool {
        guard registration.product != "Shaker", !site.fields.isEmpty,
              Self.identifier(registration.product), Self.identifier(registration.type, qualified: true),
              site.editorType == nil || site.editorType == registration.type else { return false }
        switch registration.accepts {
        case .source: return false
        case .type(let name): return name == site.modelType
        case .conforming(let name): return site.conformances.contains(name)
        }
    }

    private static func identifier(_ value: String, qualified: Bool = false) -> Bool {
        guard (1...180).contains(value.utf8.count) else { return false }
        let names = value.split(separator: ".", omittingEmptySubsequences: false)
        return (qualified || names.count == 1) && names.allSatisfy { part in
            guard let first = part.first, first == "_" || first.isLetter else { return false }
            return part.allSatisfy { $0.isASCII && ($0 == "_" || $0.isNumber || $0.isLetter) }
        }
    }
}
