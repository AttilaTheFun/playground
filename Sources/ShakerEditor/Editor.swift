#if canImport(SwiftUI)
import SwiftUI

public typealias EditorBinding<Value> = Binding<Value>
public typealias EditorView = View
#else
/// Lets command-line hosts exercise the same editor and key paths without a view tree.
public protocol EditorView {}

@dynamicMemberLookup
public struct EditorBinding<Value> {
    private let read: () -> Value
    private let write: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        read = get
        write = set
    }

    public var wrappedValue: Value {
        get { read() }
        nonmutating set { write(newValue) }
    }

    public subscript<Member>(dynamicMember path: WritableKeyPath<Value, Member>) -> EditorBinding<Member> {
        EditorBinding<Member>(get: { wrappedValue[keyPath: path] }, set: { wrappedValue[keyPath: path] = $0 })
    }
}
#endif

/// The names already shared with this editor. Use this to omit controls for
/// unavailable fields. Binding and host checks enforce access independently.
public struct EditorContext: Equatable, Sendable {
    private let fields: Set<String>

    public init(allowedFields: Set<String>) {
        fields = allowedFields
    }

    public func allows(_ field: String) -> Bool { fields.contains(field) }
}

/// A SwiftUI view over the host's source binding. `@Editing` supplies the initializer.
@MainActor
public protocol Editor<Model>: EditorView {
    associatedtype Model
    init(editing: EditorBinding<Model>)
    init(editing: EditorBinding<Model>, context: EditorContext)
}

public extension Editor {
    init(editing: EditorBinding<Model>, context: EditorContext) {
        self.init(editing: editing)
    }
}

/// A lazy factory for a single #Editor site. The host can index sites without constructing models.
@MainActor
public struct EditorDeclaration<Model> {
    public let name: String
    public let editor: (any Editor<Model>.Type)?
    public let makeModel: @MainActor () -> Model

    public init(
        _ name: String? = nil, using editor: (any Editor<Model>.Type)? = nil,
        _ makeModel: @escaping @MainActor () -> Model
    ) {
        self.name = name ?? String(describing: Model.self)
        self.editor = editor
        self.makeModel = makeModel
    }
}
