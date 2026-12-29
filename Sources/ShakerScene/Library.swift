/// A document carries the resolved hierarchy and this optional reference.
/// Reading an asset never requires its package or evaluates Swift.
public struct AssetReference: Codable, Sendable, Equatable {
    public let id: String
    public let style: String
    public init(_ id: String, style: String) {
        self.id = id
        self.style = style
    }
}

/// Register factories in trusted Swift code. A style changes the materials
/// of a model while keeping its part IDs and geometry stable.
public struct ModelAsset: Sendable {
    public struct Style: Sendable {
        public let id: String
        public let title: String
        public let expression: String
        fileprivate let make: @Sendable () -> Node
        public init<M: Model>(
            _ id: String, _ title: String, _ expression: String, build: @escaping @Sendable () -> M
        ) {
            self.id = id
            self.title = title
            self.expression = expression
            make = { build().node }
        }
    }

    public let module: String
    public let symbol: String
    public let title: String
    public let styles: [Style]
    public var id: String { module + "." + symbol }

    public init(_ module: String, _ symbol: String, title: String, defaultStyle: Style, alternatives: [Style] = [])
    {
        self.module = module
        self.symbol = symbol
        self.title = title
        styles = [defaultStyle] + alternatives
    }

    public func instance(style: String? = nil) throws -> Node {
        let key = style ?? styles[0].id
        guard let selected = styles.first(where: { $0.id == key }) else { throw SceneError.invalidField(key) }
        var result = selected.make()
        result.asset = AssetReference(id, style: key)
        return result
    }

    /// Repaint only the parts that still use their previous default.
    /// Hand-edited finishes, additional children and placements are preserved.
    public func restyled(_ node: Node, to style: String) throws -> Node {
        guard let source = node.asset, source.id == id else { throw SceneError.invalidNode(node.id) }
        let original = try instance(style: source.style)
        let replacement = try instance(style: style)
        func update(_ target: inout Node, _ old: Node, _ new: Node) {
            if target.material == old.material { target.material = new.material }
            for index in target.children.indices {
                let id = target.children[index].id
                guard let before = old.children.first(where: { $0.id == id }),
                    let after = new.children.first(where: { $0.id == id })
                else { continue }
                update(&target.children[index], before, after)
            }
        }
        var result = node
        update(&result, original, replacement)
        result.asset = replacement.asset
        return result
    }
}

public struct ModelLibrary: Sendable {
    public let assets: [ModelAsset]
    public init(_ assets: [ModelAsset]) throws {
        var ids = Set<String>()
        for item in assets {
            guard !item.module.isEmpty, !item.symbol.isEmpty, ids.insert(item.id).inserted,
                item.styles.allSatisfy({ !$0.id.isEmpty }), Set(item.styles.map(\.id)).count == item.styles.count
            else { throw SceneError.invalidField(item.id) }
        }
        self.assets = assets
    }
    public func asset(_ id: String) throws -> ModelAsset {
        guard let selected = assets.first(where: { $0.id == id }) else { throw SceneError.invalidField(id) }
        return selected
    }
}
