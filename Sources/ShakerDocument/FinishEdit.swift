import ShakerAnimation
import ShakerMaterials
import ShakerScene

/// Indices run from the base outwards. A move names the final index.
/// A track targets a particular layer, even if two layers use the same finish.
public enum FinishEdit: Codable, Equatable, Sendable {
    case base(Material)
    case append(Material.Layer)
    case move(from: Int, to: Int)
    case remove(Int)

    func apply(_ path: String, to document: inout Document) throws {
        guard let node = document.scene.node(at: path), node.geometry != nil else {
            throw SceneError.invalidNode(path)
        }
        var paint = node.material
        var order = Array(paint.layers.indices)
        switch self {
        case .base(var replacement):
            guard replacement.layers.isEmpty else { throw SceneError.invalidField("material.layers") }
            replacement.layers = paint.layers
            paint = replacement
        case .append(let layer):
            paint.layers.append(layer)
        case .move(let from, let to):
            guard order.indices.contains(from), order.indices.contains(to) else {
                throw SceneError.invalidField("material.layer")
            }
            let old = order.remove(at: from)
            order.insert(old, at: to)
            paint.layers = order.map { node.material.layers[$0] }
        case .remove(let i):
            guard order.indices.contains(i) else { throw SceneError.invalidField("material.layer") }
            order.remove(at: i)
            paint.layers.remove(at: i)
        }
        guard paint.isValid else { throw SceneError.invalidField("material") }

        var clip = document.animation
        if var updated = clip, order != Array(node.material.layers.indices) {
            let prefix = "material.layer."
            for index in updated.tracks.indices where updated.tracks[index].path == path {
                guard case .property(let key) = updated.tracks[index].target,
                    key.hasPrefix(prefix), let old = Int(key.dropFirst(prefix.count))
                else { continue }
                guard let new = order.firstIndex(of: old) else {
                    // Never let the next finish silently inherit a deleted
                    // layer's animation. Explicitly remove its keys first.
                    throw SceneError.invalidField(key)
                }
                updated.tracks[index].target = .property(prefix + String(new))
            }
            clip = updated
        }
        try document.scene.edit(path) { $0.material = paint }
        document.animation = clip
    }
}
