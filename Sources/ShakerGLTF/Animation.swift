import Foundation
import ShakerAnimation
import ShakerGeometry
import ShakerScene

struct Animation: Encodable {
    struct Channel: Encodable {
        struct Target: Encodable {
            var node: Int
            var path: String
        }
        var sampler: Int
        var target: Target
    }
    struct Sampler: Encodable {
        var input: Int
        var output: Int
        var interpolation: String
    }
    var name: String
    var channels: [Channel] = []
    var samplers: [Sampler] = []
}

extension Writer {
    mutating func animation(_ clip: Clip, scene: Scene) throws -> Animation {
        var result = Animation(name: clip.name)
        let groups = Dictionary(grouping: clip.tracks, by: { $0.path })
        for path in groups.keys.sorted() {
            guard let index = paths[path], let node = scene.node(at: path), let tracks = groups[path] else {
                throw GLTFError.hiddenTarget(path)
            }
            let channels = try Dictionary(grouping: tracks) { track -> String in
                switch track.target {
                case .rotation: return "rotation"
                case .property(let field):
                    if field.hasPrefix("position.") { return "translation" }
                    if field.hasPrefix("scale.") { return "scale" }
                    throw GLTFError.unsupportedTrack(path + "/" + field)
                }
            }
            for name in channels.keys.sorted() {
                guard let group = channels[name] else { continue }
                let hold = group.allSatisfy { $0.interpolation == .hold }
                if !hold && group.contains(where: { $0.interpolation == .hold }) {
                    throw GLTFError.inconsistentInterpolation(path)
                }
                let times = try sampleTimes(group, duration: clip.duration)
                let input = try binary.stream("SCALAR", count: times.count, min: [0], max: [clip.duration]) {
                    data in
                    for time in times { data.word(time.bitPattern) }
                }
                let output = try binary.stream(name == "rotation" ? "VEC4" : "VEC3", count: times.count) { data in
                    for time in times {
                        var t = node.transform
                        for track in group {
                            let value = try track.sample(at: time)
                            switch track.target {
                            case .rotation(let axis):
                                t.rotation = t.rotation * Quaternion(axis: axis, radians: value)
                            case .property(let field):
                                let i = field.hasSuffix(".x") ? 0 : field.hasSuffix(".y") ? 1 : 2
                                if name == "translation" { t.position[i] = value } else { t.scale[i] = value }
                            }
                        }
                        guard t.invertible else { throw SceneError.invalidNode(path) }
                        switch name {
                        case "rotation":
                            data.vector(t.rotation.vector)
                            data.word(t.rotation.scalar.bitPattern)
                        case "translation": data.vector(t.position)
                        default: data.vector(t.scale)
                        }
                    }
                }
                let target = Animation.Channel.Target(node: index, path: name)
                result.channels.append(.init(sampler: result.samplers.count, target: target))
                result.samplers.append(
                    .init(input: input, output: output, interpolation: hold ? "STEP" : "LINEAR"))
            }
        }
        return result
    }

    /// Preserve original key times and endpoints. A quaternion describes an
    /// orientation, so split long turns into arcs below pi before conversion.
    private func sampleTimes(_ tracks: [Track], duration: Float) throws -> [Float] {
        var times: Set<Float> = [0, duration]
        for track in tracks {
            for key in track.keys { times.insert(key.time) }
            for (a, b) in zip(track.keys, track.keys.dropFirst()) where track.interpolation != .hold {
                var steps: Float = 1
                if track.interpolation == .smooth { steps = max(steps, 16, (b.time - a.time) * 60) }
                if case .rotation = track.target {
                    steps = max(steps, abs(b.value - a.value) / (.pi * 0.5))
                }
                guard steps <= 1_000_000, times.count <= 1_000_000 else { throw GLTFError.sizeLimit }
                let n = Int(steps.rounded(.up))
                for i in 1..<n {
                    let time = a.time + (b.time - a.time) * (Float(i) / Float(n))
                    guard time > a.time, time < b.time else { throw GLTFError.sizeLimit }
                    times.insert(time)
                }
            }
        }
        return times.sorted()
    }
}

extension Writer {
    // glTF has no look-at track. Bake both parts of the camera transform,
    // preserving exact key times and keeping consecutive rotations on
    // the same quaternion hemisphere.
    mutating func addCamera(_ track: CameraTrack, duration: Float, index: Int, to result: inout Animation) throws {
        let hold = track.interpolation == .hold
        guard track.keys.count <= 1_000_000 else { throw GLTFError.sizeLimit }
        var times: Set<Float> = [0, duration]
        for key in track.keys { times.insert(key.time) }
        if !hold {
            guard duration * 60 <= 1_000_000 else { throw GLTFError.sizeLimit }
            for i in 1...max(1, Int(duration * 60)) {
                let t = Float(i) / 60
                if t < duration { times.insert(t) }
            }
        }
        let timeline = times.sorted()
        let input = try binary.stream("SCALAR", count: timeline.count, min: [0], max: [duration]) { bytes in
            for t in timeline { bytes.word(t.bitPattern) }
        }
        let views = try timeline.map { try track.sample(at: $0) }
        for name in ["translation", "rotation"] {
            let output = try binary.stream(name == "translation" ? "VEC3" : "VEC4", count: views.count) { bytes in
                var previous: Quaternion?
                for view in views {
                    if name == "translation" {
                        bytes.vector(view.eye)
                    } else {
                        var q = view.orientation
                        if let p = previous, dot(q.vector, p.vector) + q.scalar * p.scalar < 0 {
                            q.vector = -q.vector
                            q.scalar = -q.scalar
                        }
                        bytes.vector(q.vector)
                        bytes.word(q.scalar.bitPattern)
                        previous = q
                    }
                }
            }
            let target = Animation.Channel.Target(node: index, path: name)
            result.channels.append(.init(sampler: result.samplers.count, target: target))
            result.samplers.append(.init(input: input, output: output, interpolation: hold ? "STEP" : "LINEAR"))
        }
    }
}
