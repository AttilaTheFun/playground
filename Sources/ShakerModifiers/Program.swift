import Destruction
import Physics
import ShakerDocument
import ShakerMaterials
import ShakerScene

/// A compiler can propose edits but has no direct access to the scene.
/// Validate names, types and ranges here even for a well-formed module.
public struct ModifierProgram: Codable, Equatable, Sendable {
    public struct Operation: Codable, Equatable, Sendable {
        public var module: String
        public var name: String
        public var arguments: [String: Float]
        public init(_ module: String, _ name: String, _ arguments: [String: Float] = [:]) {
            self.module = module
            self.name = name
            self.arguments = arguments
        }
        private var id: String { module + "." + name }
        private func check(_ labels: String...) throws {
            guard arguments.keys.allSatisfy({ labels.contains($0) }), arguments.values.allSatisfy({ $0.isFinite })
            else {
                throw SceneError.invalidField(id)
            }
        }

        func applied(to node: Node) throws -> Node {
            switch (module, name) {
            case ("Physics", "physical"):
                try check("mass", "bounce", "friction")
                guard let mass = arguments["mass"] else { throw SceneError.invalidField("mass") }
                let value = RigidBody(
                    mass: mass, bounce: arguments["bounce"] ?? 0.2, friction: arguments["friction"] ?? 0.42)
                guard value.component.fields.allSatisfy({ $0.accepts($0.value) }) else {
                    throw SceneError.invalidComponent(id)
                }
                return node.system(value)
            case ("Destruction", "destructible"):
                try check("energy", "health", "pieces")
                guard let count = Int(exactly: arguments["pieces"] ?? 7) else {
                    throw SceneError.invalidField("pieces")
                }
                if let health = arguments["health"] {
                    let value = Durability(health: health, pieces: count)
                    guard arguments["energy"] == nil, value.component.fields.allSatisfy({ $0.accepts($0.value) })
                    else {
                        throw SceneError.invalidComponent(id)
                    }
                    return node.system(value)
                }
                let value = Brittle(energy: arguments["energy"] ?? 0.8, pieces: count)
                guard value.component.fields.allSatisfy({ $0.accepts($0.value) }) else {
                    throw SceneError.invalidComponent(id)
                }
                return node.system(value)
            case ("ShakerScene", "oak"):
                try check()
                return node.oak()
            case ("ShakerScene", "steel"):
                try check()
                return node.steel()
            case ("ShakerScene", _):
                try check("amount")
                let amount = arguments["amount"]
                if let amount, !(0...1).contains(amount) { throw SceneError.invalidField("amount") }
                switch name {
                case "varnished": return amount.map { node.varnished(amount: $0) } ?? node.varnished()
                case "scratched": return amount.map { node.scratched(amount: $0) } ?? node.scratched()
                case "dusty": return amount.map { node.dusty(amount: $0) } ?? node.dusty()
                case "rusty": return amount.map { node.rusty(amount: $0) } ?? node.rusty()
                case "dirty": return amount.map { node.dirty(amount: $0) } ?? node.dirty()
                case "wet": return amount.map { node.wet(amount: $0) } ?? node.wet()
                default: throw SceneError.invalidField(id)
                }
            default: throw SceneError.invalidField(id)
            }
        }
    }
    public var version: Int
    public var operations: [Operation]
    public init(_ operations: [Operation], version: Int = 1) {
        self.operations = operations
        self.version = version
    }

    public func apply(to node: Node) throws -> Node {
        guard (1...2).contains(version), operations.count <= 64 else { throw SceneError.invalidDocument }
        let result = try operations.reduce(node) { try $1.applied(to: $0) }
        try Scene("Candidate") { result }.validate()
        return result
    }

    /// Rebuild a leaf from its original surface so re-evaluation never stacks
    /// finishes. A removed call also removes the corresponding managed system.
    public func install(
        path: String, base: Material, source: String, revision: UInt64, inputs: FinishInputs? = nil,
        group: String? = nil, in editor: inout Editor
    )
        throws -> Bool
    {
        guard editor.revision == revision else { return false }
        guard var node = editor.document.scene.node(at: path), node.children.isEmpty, node.geometry != nil else {
            throw SceneError.invalidNode(path)
        }
        node.material = base
        node.components.removeAll {
            $0.type == RigidBody.type || $0.type == Brittle.type || $0.type == FinishInputs.type
        }
        if version == 2 {
            guard let inputs, inputs.valid else { throw SceneError.invalidField("inputs") }
            node.install(inputs.component)
        }
        let next = try apply(to: node)
        try editor.apply(
            [
                .appearance(path: path, material: next.material, components: next.components),
                .source(file: "Finish.swift", swift: source),
            ], group: group)
        return true
    }
}
