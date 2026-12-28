import ShakerGeometry
import ShakerScene

public struct Keyframe: Equatable, Codable, Sendable {
    public var time: Float
    public var value: Float
    public init(_ time: Float, _ value: Float) {
        self.time = time
        self.value = value
    }
}

/// Rotation is relative to the authored pose in local space. Keeping an
/// unwrapped angle preserves whole turns on gears and watch hands.
public struct Track: Equatable, Codable, Sendable {
    public enum Target: Equatable, Codable, Sendable {
        case property(String)
        case rotation(axis: Vector3)
    }
    public enum Interpolation: String, Codable, Sendable {
        case hold, linear, smooth
    }
    public var path: String
    public var target: Target
    public var keys: [Keyframe]
    public var interpolation: Interpolation

    public init(_ path: String, _ target: Target, _ keys: [Keyframe], interpolation: Interpolation = .linear) {
        self.path = path
        self.target = target
        self.keys = keys
        self.interpolation = interpolation
    }

    public func sample(at time: Float) throws -> Float {
        guard time.isFinite, let first = keys.first, let last = keys.last else {
            throw SceneError.invalidField(path)
        }
        if time <= first.time { return first.value }
        if time >= last.time { return last.value }
        var low = 0
        var high = keys.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if keys[mid].time <= time { low = mid } else { high = mid }
        }
        let a = keys[low]
        let b = keys[high]
        if interpolation == .hold { return a.value }
        var t = (time - a.time) / (b.time - a.time)
        if interpolation == .smooth { t = t * t * (3 - 2 * t) }
        return a.value * (1 - t) + b.value * t
    }

    func apply(_ value: Float, to node: inout Node) throws {
        switch target {
        case .rotation(let axis):
            guard axis.finite, axis.lengthSquared.isFinite, axis.lengthSquared > 1e-12 else {
                throw SceneError.invalidField(path)
            }
            // Avoid rounding the authored quaternion again at neutral keys.
            if value != 0 {
                node.transform.rotation = node.transform.rotation * Quaternion(axis: axis, radians: value)
            }
        case .property(let key):
            try node.setProperty(key, to: value)
        }
    }
}

public struct Clip: Equatable, Codable, Sendable {
    public var name: String
    public var duration: Float
    public var tracks: [Track]
    public var camera: CameraTrack?

    public init(_ name: String, duration: Float, tracks: [Track], camera: CameraTrack? = nil) {
        self.name = name
        self.duration = duration
        self.tracks = tracks
        self.camera = camera
    }

    public func validate(for scene: Scene) throws {
        guard duration.isFinite, duration > 0 else { throw SceneError.invalidField("duration") }
        try camera?.validate(duration: duration)
        var animated: [String: Set<String>] = [:]
        for track in tracks {
            guard let node = scene.node(at: track.path) else { throw SceneError.missingNode(track.path) }
            var field = "rotation"
            if case .property(let key) = track.target {
                field = key
                if let property = node.properties.first(where: { $0.id == key }),
                    property.step > 0 && track.interpolation != .hold
                {
                    throw SceneError.invalidField(key)
                }
            }
            guard animated[track.path, default: []].insert(field).inserted, !track.keys.isEmpty else {
                throw SceneError.invalidField(track.path)
            }
            var previous: Float = -1
            for key in track.keys {
                guard key.time > previous, key.time >= 0, key.time <= duration, key.value.isFinite else {
                    throw SceneError.invalidField(track.path)
                }
                var probe = node
                try track.apply(key.value, to: &probe)
                previous = key.time
            }
        }
    }

    /// Evaluate from the same base scene on every seek. Missing targets and
    /// invalid combinations of animated properties fail the whole frame.
    public func pose(_ base: Scene, at time: Float, looping: Bool = false) throws -> Scene {
        guard time.isFinite, duration.isFinite, duration > 0 else { throw SceneError.invalidField("time") }
        var t = max(0, min(time, duration))
        if looping {
            t = time.truncatingRemainder(dividingBy: duration)
            if t < 0 { t += duration }
        }
        var scene = base
        if let camera { scene.camera = try camera.sample(at: t) }
        for track in tracks {
            let value = try track.sample(at: t)
            try scene.edit(track.path) { node in try track.apply(value, to: &node) }
        }
        try scene.validate()
        return scene
    }
}
