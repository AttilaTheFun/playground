import Foundation

/// A guest's typed half of a single-edit binding. Construct the model with its
/// local defaults and apply only the fields in the host's grant. A successful
/// setter produces one reply. Recreate the endpoint after host acknowledgement.
@MainActor public final class EditorEndpoint<Custom: Editor> where Custom.Model: EditableModel {
    public enum Failure: Error { case invalidSnapshot, invalidField }

    private struct Snapshot: Decodable {
        let generation: String
        let fields: [String: String]
    }

    private let snapshot: Snapshot
    private var model: Custom.Model
    public private(set) var reply: Data?

    public init(_ editor: Custom.Type, snapshot data: Data, initial: Custom.Model) throws {
        guard data.count <= 65_536, let input = try? JSONDecoder().decode(Snapshot.self, from: data),
              !input.generation.isEmpty, (1...32).contains(input.fields.count) else { throw Failure.invalidSnapshot }
        var model = initial
        var unmatched = Set(input.fields.keys)
        for field in Custom.Model.editableFields {
            if let value = input.fields[field.name] {
                guard unmatched.remove(field.name) != nil else { throw Failure.invalidField }
                try Self.set(value, field: field, in: &model)
            }
        }
        guard unmatched.isEmpty else { throw Failure.invalidField }
        snapshot = input
        self.model = model
    }

    public var binding: EditorBinding<Custom.Model> {
        EditorBinding(get: { self.model }, set: { self.accept($0) })
    }

    /// Construct the editor with exactly the field names in the snapshot.
    public var editor: Custom {
        Custom(editing: binding, context: EditorContext(allowedFields: Set(snapshot.fields.keys)))
    }

    private func accept(_ next: Custom.Model) {
        guard reply == nil else { return }
        var message: [String: String]?
        for field in Custom.Model.editableFields {
            let old = Self.string(field, in: model)
            let new = Self.string(field, in: next)
            // A composed and a decomposed spelling can be equal in Swift
            // even though the authored UTF-8 bytes changed.
            if let old, let new, old.utf8.elementsEqual(new.utf8) { continue }
            if old == nil, new == nil { continue }
            guard message == nil, snapshot.fields[field.name] != nil, let new, new.utf8.count <= 4096 else { return }
            message = ["generation": snapshot.generation, "field": field.name, "value": new]
        }
        guard let message, let data = try? JSONEncoder().encode(message), data.count <= 16_384 else { return }
        reply = data
        model = next
    }

    private static func set<F: EditableField>(_ text: String, field: F, in model: inout Custom.Model) throws
        where F.Model == Custom.Model {
        let value: Any?
        switch F.Value.self {
        case is String.Type: value = text
        case is Int.Type: value = Int(text)
        case is UInt.Type: value = UInt(text)
        case is Bool.Type: value = Bool(text)
        case is Float.Type: value = Float(text)
        case is Double.Type: value = Double(text)
        default: throw Failure.invalidField
        }
        guard let typed = value as? F.Value else { throw Failure.invalidField }
        model[keyPath: field.keyPath] = typed
    }

    private static func string<F: EditableField>(_ field: F, in model: Custom.Model) -> String?
        where F.Model == Custom.Model {
        switch model[keyPath: field.keyPath] {
        case let n as Float: String(n)
        case let n as Double: String(n)
        case let n as Int: String(n)
        case let n as UInt: String(n)
        case let n as Bool: String(n)
        case let text as String: text
        default: nil
        }
    }
}
