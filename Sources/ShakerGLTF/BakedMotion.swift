import Foundation
import ShakerGeometry
import ShakerScene

extension GLTF {
    /// Sample a simulation without linking its engine into the exporter. A path
    /// identifies one continuous lifetime with a fixed mesh, material and scale.
    /// Add children for cracks or replace an object with new roots for debris.
    public static func baked(
        _ initial: Scene, steps: Int, rate: Int = 120, includeCamera: Bool = true,
        advance: () throws -> Scene
    ) throws -> Data {
        var recording = try Recording(initial, steps: steps, rate: rate, includeCamera: includeCamera)
        for _ in 0..<steps {
            try Task.checkCancellation()
            try recording.append(advance())
        }
        return try recording.binary()
    }

    /// Incremental form for interactive hosts. The initial pose is tick zero.
    /// An invalid frame cancels the recording so partial data cannot escape.
    public struct Recording: Sendable {
        private var motion: Motion
        private var combined: Scene
        private let includeCamera: Bool
        private var next = 0
        public init(_ initial: Scene, steps: Int, rate: Int = 120, includeCamera: Bool = true) throws {
            guard (1...72_000).contains(steps), (1...10_000).contains(rate) else { throw GLTFError.sizeLimit }
            motion = Motion(steps: steps, rate: rate)
            combined = initial
            combined.roots = []
            self.includeCamera = includeCamera
            try append(initial)
        }

        public mutating func append(_ frame: Scene) throws {
            guard (0...motion.steps).contains(next) else { throw SceneError.invalidDocument }
            let tick = next
            next = -1
            var sample = frame
            // The panorama stays in the source project. Avoid walking every
            // pixel of the same environment map at every simulation step.
            sample.environment = nil
            try sample.validate()
            if includeCamera && sample.camera != combined.camera { throw GLTFError.unsupportedTrack("camera") }
            try motion.collect(sample.roots, tick: tick, parent: "", scene: &combined)
            next = tick + 1
        }

        public func binary() throws -> Data {
            guard next == motion.steps + 1 else { throw SceneError.invalidDocument }
            return try encode(combined, animation: nil, includeCamera: includeCamera, motion: motion)
        }
    }
}

struct Motion: Sendable {
    struct Lifetime: Sendable {
        let first: Int
        let model: Node
        var poses: [Transform] = []
        var end: Int { first + poses.count }
    }
    let steps: Int
    let rate: Int
    var tracks: [String: Lifetime] = [:]
    var budget = 2_000_000
    func time(_ tick: Int) -> Float { Float(tick) / Float(rate) }

    mutating func collect(_ nodes: [Node], tick: Int, parent: String, scene: inout Scene) throws {
        for node in nodes where !node.hidden {
            guard budget > 0 else { throw GLTFError.sizeLimit }
            budget -= 1
            let path = parent.isEmpty ? node.id : parent + "/" + node.id
            if tracks[path] == nil {
                guard tracks.count < 100_000 else { throw GLTFError.sizeLimit }
                var base = node
                base.children = []
                if parent.isEmpty {
                    scene.roots.append(base)
                } else {
                    try scene.edit(parent) { $0.children.append(base) }
                }
                tracks[path] = Lifetime(first: tick, model: base)
            }
            // Don't keep a copy of the pose array across append.
            guard tracks[path]?.end == tick, let model = tracks[path]?.model,
                model.geometry == node.geometry, model.subdivision == node.subdivision,
                model.material == node.material, model.transform.scale == node.transform.scale,
                model.light == node.light
            else { throw GLTFError.unsupportedTrack(path) }
            tracks[path]?.poses.append(node.transform)
            try collect(node.children, tick: tick, parent: path, scene: &scene)
        }
    }
}

extension Writer {
    mutating func animation(_ motion: Motion) throws -> Animation {
        var record = Animation(name: "Simulation")
        for path in motion.tracks.keys.sorted() {
            guard let index = paths[path], let track = motion.tracks[path] else {
                throw GLTFError.hiddenTarget(path)
            }
            let base = track.model.transform
            let translate = track.poses.contains { $0.position != base.position }
            let rotate = track.poses.contains { $0.rotation != base.rotation }
            if translate || rotate {
                let input = try binary.stream(
                    "SCALAR", count: track.poses.count, min: [motion.time(track.first)],
                    max: [motion.time(track.end - 1)]
                ) { bytes in
                    for tick in track.first..<track.end { bytes.word(motion.time(tick).bitPattern) }
                }
                if translate {
                    let output = try binary.stream("VEC3", count: track.poses.count) { bytes in
                        for pose in track.poses { bytes.vector(pose.position) }
                    }
                    record.add(input, output, node: index, path: "translation")
                }
                if rotate {
                    let output = try binary.stream("VEC4", count: track.poses.count) { bytes in
                        var previous = base.rotation
                        for pose in track.poses {
                            var q = pose.rotation.normalized
                            if dot(previous.vector, q.vector) + previous.scalar * q.scalar < 0 {
                                q.vector = -q.vector
                                q.scalar = -q.scalar
                            }
                            bytes.vector(q.vector)
                            bytes.word(q.scalar.bitPattern)
                            previous = q
                        }
                    }
                    record.add(input, output, node: index, path: "rotation")
                }
            }
            // A STEP sampler switches the geometry on the exact tick of the
            // impact. The non-animated pose must also show only frame zero.
            if track.first > 0 || track.end <= motion.steps {
                let ticks = Set([0, track.first, min(track.end, motion.steps), motion.steps]).sorted()
                if track.first > 0 { nodes[index].scale = [0, 0, 0] }
                let input = try binary.stream(
                    "SCALAR", count: ticks.count, min: [0], max: [motion.time(motion.steps)]
                ) { bytes in
                    for tick in ticks { bytes.word(motion.time(tick).bitPattern) }
                }
                let output = try binary.stream("VEC3", count: ticks.count) { bytes in
                    for tick in ticks {
                        bytes.vector((track.first..<track.end).contains(tick) ? base.scale : .zero)
                    }
                }
                record.add(input, output, node: index, path: "scale", interpolation: "STEP")
            }
        }
        guard !record.channels.isEmpty else { throw GLTFError.unsupportedTrack("no motion") }
        return record
    }
}

extension Animation {
    mutating func add(_ input: Int, _ output: Int, node: Int, path: String, interpolation: String = "LINEAR") {
        let target = Channel.Target(node: node, path: path)
        channels.append(.init(sampler: samplers.count, target: target))
        samplers.append(.init(input: input, output: output, interpolation: interpolation))
    }
}
