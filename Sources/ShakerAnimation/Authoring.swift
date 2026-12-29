import ShakerGeometry
import ShakerScene

extension Clip {
    /// Replace an exact key, insert one in order, or remove it with nil.
    /// A new track starts at the authored value when its first edit is later
    /// than zero. Recording an existing track preserves its interpolation.
    public mutating func key(
        path: String, target: Track.Target, time: Float, value: Float?, in scene: Scene
    ) throws {
        guard time.isFinite, time >= 0, time <= duration else { throw SceneError.invalidField("time") }
        guard let node = scene.node(at: path) else { throw SceneError.missingNode(path) }
        var next = self
        if let index = tracks.firstIndex(where: { $0.path == path && $0.target == target }) {
            var track = tracks[index]
            track.keys.removeAll { $0.time == time }
            if let value {
                let at = track.keys.firstIndex { $0.time > time } ?? track.keys.endIndex
                track.keys.insert(Keyframe(time, value), at: at)
            }
            if track.keys.isEmpty { next.tracks.remove(at: index) } else { next.tracks[index] = track }
        } else if let value {
            let start: Float
            let interpolation: Track.Interpolation
            switch target {
            case .property(let field):
                guard let property = node.properties.first(where: { $0.id == field }) else {
                    throw SceneError.invalidField(field)
                }
                start = property.value
                interpolation = property.step > 0 ? .hold : .smooth
            case .rotation:
                // One unwrapped angle track per node. Changing axes silently
                // would reinterpret all the existing gear and hand motion.
                start = 0
                interpolation = .linear
            }
            var keys = [Keyframe(time, value)]
            if time > 0 { keys.insert(.init(0, start), at: 0) }
            next.tracks.append(Track(path, target, keys, interpolation: interpolation))
        }
        try next.validate(for: scene)
        _ = try next.pose(scene, at: time)
        self = next
    }

    public mutating func keyCamera(at time: Float, camera value: Camera?, in scene: Scene) throws {
        guard time.isFinite, time >= 0, time <= duration else { throw SceneError.invalidField("time") }
        var track = camera ?? CameraTrack([])
        if camera == nil && time > 0 && value != nil { track.keys.append(CameraKey(0, scene.camera)) }
        track.keys.removeAll { $0.time == time }
        if let value {
            let at = track.keys.firstIndex { $0.time > time } ?? track.keys.endIndex
            track.keys.insert(CameraKey(time, value), at: at)
        }
        if !track.keys.isEmpty { try track.validate(duration: duration) }
        camera = track.keys.isEmpty ? nil : track
    }

    /// Count the markers visible across all object lanes and the camera.
    /// Several keyed properties at the same time on one object share a marker.
    public var keyCount: Int {
        var lanes: [String: Set<Float>] = [:]
        for track in tracks {
            for key in track.keys { lanes[track.path, default: []].insert(key.time) }
        }
        return lanes.values.reduce(camera?.keys.count ?? 0) { $0 + $1.count }
    }

    /// All key times for a selected node or the camera, sorted and unique.
    public func times(for path: String?) -> [Float] {
        guard let path else { return camera?.keys.map(\.time) ?? [] }
        return Set(tracks.filter { $0.path == path }.flatMap { $0.keys.map(\.time) }).sorted()
    }
}
