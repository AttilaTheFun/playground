import ShakerGeometry
import ShakerScene

extension Document {
    /// Generated siblings follow Swift order. Editor-only additions retain
    /// their relative order at the end of the parent. A Swift edit wins a
    /// conflict at the same property, never at an unrelated sibling.
    func reconciling(_ incoming: Scene, source: String) throws -> Scene {
        guard let base = generatedScene, base != scene else { return incoming }
        // Edit.apply can be used outside Editor, or after other operations
        // in a batch. Establish depth limits and local uniqueness first.
        try base.validate()
        try scene.validate()
        try incoming.validate()
        var next = incoming
        next.camera = merge(base.camera, scene.camera, incoming.camera)
        next.name = merge(base.name, scene.name, incoming.name)
        next.environment = merge(base.environment, scene.environment, incoming.environment)
        next.background = merge(base.background, scene.background, incoming.background)
        let sameProgram = sources["Scene.swift"] == source && base.inputs == incoming.inputs
        next.roots = try reconcileList(base.roots, scene.roots, incoming.roots, by: \.id) {
            try resolveNode($0, $1, $2, sameProgram: sameProgram)
        }
        return next
    }
}

private func merge<T: Equatable>(_ base: T, _ visual: T, _ authored: T) -> T {
    authored == base ? visual : authored
}

/// A manual deletion remains effective while the item still exists in
/// Swift. When Swift stops emitting an item its whole subtree goes away.
/// Adding the same ID in both places is ambiguous and aborts the build.
private func reconcileList<T>(
    _ old: [T], _ visual: [T], _ incoming: [T],
    by key: KeyPath<T, String>, combine: (T, T, T) throws -> T
) throws -> [T] {
    let base = Dictionary(uniqueKeysWithValues: old.map { ($0[keyPath: key], $0) })
    let current = Dictionary(uniqueKeysWithValues: visual.map { ($0[keyPath: key], $0) })
    var result: [T] = []
    for item in incoming {
        let id = item[keyPath: key]
        if let prior = base[id] {
            if let edited = current[id] { result.append(try combine(prior, edited, item)) }
        } else {
            guard current[id] == nil else { throw SceneError.duplicateID(id) }
            result.append(item)
        }
    }
    result.append(contentsOf: visual.filter { base[$0[keyPath: key]] == nil })
    return result
}

// Native and Wasm trigonometry can round procedural transforms differently.
// Only tolerate a few representable steps for a rerun of the same inputs and
// source. Unedited properties always take the incoming representation.
private func close(_ a: Float, _ b: Float) -> Bool {
    a == b || (a.sign == b.sign && abs(Int64(a.bitPattern) - Int64(b.bitPattern)) <= 4)
}

private func combineAxes(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ sameProgram: Bool) -> Vector3 {
    func axis(_ x: Float, _ y: Float, _ z: Float) -> Float {
        if sameProgram && x != y && close(x, z) { return y }
        return merge(x, y, z)
    }
    return [axis(a.x, b.x, c.x), axis(a.y, b.y, c.y), axis(a.z, b.z, c.z)]
}

private func resolveNode(_ a: Node, _ b: Node, _ c: Node, sameProgram: Bool) throws -> Node {
    if a == b { return c }
    if a == c { return b }
    var node = c
    node.name = merge(a.name, b.name, c.name)
    node.hidden = merge(a.hidden, b.hidden, c.hidden)
    node.asset = merge(a.asset, b.asset, c.asset)
    node.transform.position = combineAxes(
        a.transform.position, b.transform.position, c.transform.position, sameProgram)
    node.transform.scale = combineAxes(a.transform.scale, b.transform.scale, c.transform.scale, sameProgram)
    let old = a.transform.rotation
    let new = c.transform.rotation
    if sameProgram, old != b.transform.rotation, close(old.scalar, new.scalar),
        close(old.vector.x, new.vector.x), close(old.vector.y, new.vector.y), close(old.vector.z, new.vector.z)
    {
        node.transform.rotation = b.transform.rotation
    } else {
        node.transform.rotation = merge(old, b.transform.rotation, new)
    }
    node.geometry = try resolveGeometry(a.geometry, b.geometry, c.geometry)
    node.subdivision = merge(a.subdivision, b.subdivision, c.subdivision)
    node.material = merge(a.material, b.material, c.material)
    node.light = merge(a.light, b.light, c.light)
    node.components = try reconcileList(a.components, b.components, c.components, by: \.type) {
        old, visual, authored in
        var component = authored
        component.fields = try reconcileList(old.fields, visual.fields, authored.fields, by: \.id) {
            prior, edit, next in
            var field = next
            if prior.value == next.value, next.accepts(edit.value), next.unit == prior.unit {
                field.value = edit.value
            }
            return field
        }
        return component
    }
    node.children = try reconcileList(a.children, b.children, c.children, by: \.id) {
        try resolveNode($0, $1, $2, sameProgram: sameProgram)
    }
    return node
}

private func resolveGeometry(_ base: Geometry?, _ visual: Geometry?, _ authored: Geometry?) throws -> Geometry? {
    guard case .vase(let a) = base, case .vase(let b) = visual, case .vase(let c) = authored,
        a.samples == nil, b.samples == nil, c.samples == nil
    else { return merge(base, visual, authored) }
    var vase = c
    vase.height = merge(a.height, b.height, c.height)
    vase.base = merge(a.base, b.base, c.base)
    vase.neck = merge(a.neck, b.neck, c.neck)
    vase.bulge = merge(a.bulge, b.bulge, c.bulge)
    vase.wall = merge(a.wall, b.wall, c.wall)
    vase.segments = merge(a.segments, b.segments, c.segments)
    try vase.validate()
    return .vase(vase)
}
