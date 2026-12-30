import Destruction
import Foundation
import Observation
#if os(iOS) || os(macOS)
    import Metal
#endif
import Physics
import ShakerAnimation
import ShakerAutomation
import ShakerDocument
import ShakerExamples
import ShakerGeometry
import ShakerLive
import ShakerMaterials
import ShakerRendering
import ShakerScene

enum Tool: String, CaseIterable {
    case orbit, pan, move, rotate, scale, shoot
    var transform: TransformTool? { TransformTool(rawValue: rawValue) }
    var label: String {
        switch self {
        case .orbit: "Orbit"
        case .pan: "Pan"
        case .move: "Move"
        case .rotate: "Rotate"
        case .scale: "Scale"
        case .shoot: "Shoot"
        }
    }
}

@MainActor
@Observable
final class Session {
    let models: ModelLibrary
    var placement: Placement?
    var editor: Editor
    var camera: Camera
    var followingCamera = false
    var autoKey = false
    var cameraLane = false
    @ObservationIgnored private var initialAngle: Float = 0
    var hasCameraTrack: Bool { editor.document.animation?.camera != nil }
    var tool: Tool = .orbit
    var heavyShot = true
    var canShoot: Bool { hasPhysics && editor.document.animation == nil }
    var showingCode = false
    var software = false
    var framing = Presentation.Framing.fit
    var tap = Presentation.Tap.play
    var sound = false
    var inPlayer = false
    var brightness: Double = 1
    var renderedRevision: UInt64?
    var waitingForPreview: Bool {
        !usesHardware && !playing && renderedRevision != invalidated
    }
    #if os(iOS)
        var pickingFile = false
        var importingHDR = false
        var pendingFile: SceneFile?
        var offeringFile = false
    #endif
    var exporting = false
    @ObservationIgnored var exportTask: Task<Void, Never>?
    var exportPercent: Int?
    var traceHeight = 270
    var traceSamples = 8
    var traceBounces = 2
    #if os(iOS) || os(macOS)
        @ObservationIgnored let metalAvailable = MTLCreateSystemDefaultDevice() != nil
    #endif
    var usesHardware: Bool { hasGPU && !software }
    #if os(macOS)
        @ObservationIgnored let nativeScene = MacScene()
    #endif
    var sceneBuffer = ""
    var savedScript = ""
    var fileDrafts = SourceDrafts()
    var scriptDiagnostic = ""
    var buildingScene = false
    var adjustingInputs = false
    var suggestedInputs: [String: Float] = [:]
    var hasScript: Bool { editor.document.sources["Scene.swift"] != nil }
    var hasProfile: Bool {
        if hasScript { return false }
        guard case .vase = scene.node(at: live.path)?.geometry else { return false }
        return true
    }
    var hasPhysics: Bool { scene.roots.contains { $0.component(RigidBody.type) != nil } }
    var fallingStudy: Bool {
        scene.name == "The falling vase" && hasProfile && scene.node(at: "counter") != nil
            && scene.node(at: live.path)?.component(RigidBody.type) != nil
            && !scene.roots.contains { $0.component(Launch.type) != nil }
    }
    var physicsLabel: String {
        let target = editor.selected?.component(Brittle.type) == nil ? live.path : (path ?? live.path)
        guard let vase = scene.node(at: target), vase.component(Brittle.type) != nil,
            vase.component(RigidBody.type) != nil
        else { return "Physics" }
        guard let current = presented.node(at: target) else { return "Broken" }
        guard let state = Durability(node: current) else { return "Physics" }
        return "Health " + number(state.remaining, decimals: 1) + " / " + number(state.health, decimals: 1)
    }
    var hasTimeline: Bool { hasPhysics || editor.document.animation != nil }
    var presented: Scene
    var versions: [String] = []
    var currentVersion: String?
    var savedRadius = LiveVase.defaultSource
    var savedFinish = Session.defaultFinish
    var isDirty: Bool {
        editor.hasUnsavedChanges || !unsavedSwiftFiles.isEmpty
    }
    var versionTitles: [String: String] = [:]
    var status = ""
    var failure = ""
    var expanded: Set<String> = []
    var elapsed: Float = 0
    var playing = false
    var showingSnowshift = false

    func showSnowshift() {
        attempt {
            try saveIfNeeded()
            cancelBuild()
            playing = false
            showingSnowshift = true
        }
    }
    var frame: Frame
    var invalidated: UInt64 = 1
    var triangleCount: Int { frame.triangleCount }
    var path: String? { editor.selection }
    var node: Node? {
        if recording, let path { return presented.node(at: path) }
        return editor.selected
    }
    var scene: Scene { editor.document.scene }
    var duration: Float { editor.document.animation?.duration ?? 2 }
    static let defaultFinish = """
        import ShakerScene
        import Physics
        import Destruction

        public func finish(_ node: Node) -> Node {
            node.physical(mass: 0.65, bounce: 0.14, friction: 0.38)
                .destructible(energy: 0.61, pieces: 9)
        }
        """
    @ObservationIgnored var sourceEditor: StudioProject.EditorView?
    var finishDiagnostic: String?
    var blockedFinish: String?
    var blockedProfile: String?
    var finishApproved: Bool {
        hasCompiler && (editor.document.sources["Finish.swift"] ?? Self.defaultFinish) != blockedFinish
    }
    @ObservationIgnored var colorEdits = ColorEdits()
    @ObservationIgnored var inputGesture = SliderGesture()
    func sliderGroup(_ key: String) -> String {
        #if os(WASI)
            if let profiles { return key + "/" + String(profiles.gestureID()) }
        #endif
        return inputGesture.group(key)
    }
    func sliderEditing(_ editing: Bool) {
        inputGesture.editingChanged(editing)
    }
    var finishSource = Session.defaultFinish
    var source = LiveVase.defaultSource
    var live = LiveVase(path: "vase")
    @ObservationIgnored var compileTask: Task<Void, Never>?
    func clearSimulation() { simulation = nil }
    @ObservationIgnored private var cache = MeshCache()
    @ObservationIgnored private var index: RayIndex?
    @ObservationIgnored private var simulation: PhysicsWorld?
    @ObservationIgnored private var lastUpdate: Double = 0
    @ObservationIgnored private var navigation: Camera?
    @ObservationIgnored private var drag: Handle?
    @ObservationIgnored private var dragPath: String?

    static func study() throws -> Document {
        var scene = Countertop.scene()
        scene.camera = Countertop.camera(tick: 0)
        try scene.edit("vase") { $0.name = "Lagoon vase" }
        var files = ScenePreset.vase.referenceFiles
        files["Radius.swift"] = LiveVase.defaultSource
        files["Finish.swift"] = Self.defaultFinish
        return Document(scene, sources: files)
    }

    init() throws {
        models = try Catalog.builtins
        var editor = try Editor(Self.study())
        let scene = editor.document.scene
        try editor.select("vase")
        self.editor = editor
        presented = scene
        camera = scene.camera
        frame = try Frame(scene)
    }

    func attempt(_ body: () throws -> Void) {
        do {
            try body()
            failure = ""
        } catch {
            failure = String(describing: error)
        }
    }

    func refresh() throws {
        var shown = scene
        if let active = live.active, case .vase = scene.node(at: active.path)?.geometry {
            shown = try active.preview(in: scene)
        }
        let tick = Int((elapsed * 120).rounded())
        if let clip = editor.document.animation {
            shown = try clip.pose(shown, at: elapsed)
            if followingCamera && clip.camera != nil { camera = shown.camera }
        } else if tick == 0 {
            shown.roots.removeAll { ($0.component(Launch.type)?["tick"] ?? 0) > 0 }
        } else if hasPhysics {
            if simulation == nil || (simulation?.tick ?? 0) > tick {
                var world = try PhysicsWorld(shown, systems: [FractureSystem()])
                if fallingStudy { try world.applyImpulse([1.25, 0, 0], to: "vase") }
                simulation = world
            }
            while let t = simulation?.tick, t < tick { try simulation?.step() }
            if let world = simulation { shown = world.scene }
        }
        if tool == .shoot && !canShoot { tool = .orbit }
        if inPlayer && brightness != 1 {
            let factor = Float(brightness)
            func light(_ nodes: inout [Node]) {
                for i in nodes.indices {
                    nodes[i].light?.intensity *= factor
                    if !nodes[i].children.isEmpty { light(&nodes[i].children) }
                }
            }
            light(&shown.roots)
            shown.environment?.intensity *= factor
        }
        frame = try Frame(shown, cache: &cache)
        presented = shown
        index = nil
        invalidated &+= 1
    }

    func select(_ path: String?) {
        attempt {
            try editor.select(path)
            if let path {
                var prefix = ""
                for part in path.split(separator: "/").dropLast() {
                    prefix += (prefix.isEmpty ? "" : "/") + String(part)
                    expanded.insert(prefix)
                }
            }
            invalidated &+= 1
        }
    }

    func pick(_ point: Point2, viewport: Point2) {
        if inPlayer {
            #if os(WASI)
            if sound { _ = profiles?.tapSound() }
            #endif
            if tap == .reset { resetView(); return }
            if tap == .play && hasTimeline { toggle(); return }
        }
        attempt {
            let direction = camera.ray(at: point / viewport, aspect: viewport.x / viewport.y)
            if index == nil { index = try RayIndex(frame) }
            let hit = index?.firstHit(direction)
            if let placement {
                try place(placement, hit: hit, ray: direction)
                return
            }
            if let hit {
                if tool == .shoot && canShoot {
                    try shoot(at: hit.position)
                    return
                }
                let path = frame.objects[hit.index].path
                if scene.node(at: path) != nil {
                    select(path)
                    if inPlayer { focus(aspect: viewport.x / viewport.y); select(nil) }
                }
            } else if tool == .shoot {
                status = "Aim at a visible surface"
            } else {
                select(nil)
            }
        }
    }

    func use(_ next: Tool) {
        if placement != nil { cancelPlacement() }
        if next == .shoot {
            if (fallingStudy && elapsed > 0) || elapsed >= duration { seek(0) }
            playing = false
            status = "Tap a surface to fire. Drag to orbit. Undo removes a shot."
        }
        tool = next
    }

    private func shoot(at point: Vector3) throws {
        let tick = Int((elapsed * 120).rounded())
        guard tick < Int(duration * 120), !(fallingStudy && tick > 0) else {
            status = "Choose Start before firing another shot"
            return
        }
        let ball = try Shot.ball(in: scene, from: camera, at: point, tick: tick, mass: heavyShot ? 0.04 : 0.006)
        var trial = editor
        try trial.apply([.add(parent: nil, node: ball)])
        _ = try PhysicsWorld(trial.document.scene)
        editor = trial
        simulation = nil
        try refresh()
        status = ball.name + "  ·  tick " + String(tick)
        if !playing { toggle() }
    }

    func focus(aspect: Float) {
        if let path, let next = frame.focus(path, from: camera, aspect: aspect) {
            followingCamera = false
            camera = next
        }
    }

    func toggleCamera() {
        followingCamera.toggle()
        if followingCamera { camera = presented.camera }
    }
    func resetView() {
        followingCamera = hasCameraTrack
        camera = followingCamera ? presented.camera : scene.camera
    }
    func zoom(_ factor: Float) {
        followingCamera = false
        camera = camera.dolly(factor)
    }

    func endNavigation() {
        navigation = nil
        if drag != nil { editor.endGesture() }
        drag = nil
        dragPath = nil
    }

    func navigate(start: Point2, delta: Point2, viewport: Point2, finished: Bool) {
        guard viewport.x > 1, viewport.y > 1 else { return }
        // Test the original press against screen-space handles once. Keeping
        // pointer capture on the viewport lets handles move under the cursor.
        if let drag {
            dragHandle(drag, delta: delta, finished: finished)
            return
        }
        if navigation == nil {
            for item in handles(viewport: viewport) {
                let d = item.end - start
                if d.x * d.x + d.y * d.y < 22 * 22 {
                    dragHandle(item, delta: delta, finished: finished)
                    return
                }
            }
        }
        defer { if finished { navigation = nil } }
        guard delta.x * delta.x + delta.y * delta.y > 9 else {
            if finished && navigation == nil { pick(start, viewport: viewport) }
            return
        }
        if navigation == nil { navigation = camera }
        followingCamera = false
        guard let begin = navigation else { return }
        let amount = delta / viewport.y
        camera = tool == .pan ? begin.pan(amount) : begin.orbit(amount)
    }

    func handles(viewport: Point2) -> [Handle] {
        guard !playing, elapsed == 0 || recording, let tool = tool.transform, let node, let path, !node.hidden
        else { return [] }
        var parent = Basis()
        var children = recording ? presented.roots : scene.roots
        for part in path.split(separator: "/").dropLast() {
            guard let n = children.first(where: { $0.id == part }) else { return [] }
            parent = parent.appending(n.transform)
            children = n.children
        }
        return (0..<3).compactMap {
            Handle(axis: $0, tool: tool, node: node.transform, parent: parent, camera: camera, viewport: viewport)
        }
    }

    func dragHandle(_ handle: Handle, delta: Point2, finished: Bool) {
        if drag == nil {
            drag = handle
            dragPath = path
            let track = editor.document.animation?.tracks.first { track in
                if case .rotation = track.target { return track.path == path }
                return false
            }
            initialAngle = (try? track?.sample(at: elapsed)) ?? 0
        }
        if let path, let drag, path == dragPath {
            let transform = drag.applying(delta)
            if recording {
                cameraLane = false
                let axis = ["x", "y", "z"][drag.axis]
                var unit = Vector3.zero
                unit[drag.axis] = 1
                let target: Track.Target
                let value: Float
                switch tool {
                case .move:
                    target = .property("position." + axis)
                    value = transform.position[drag.axis]
                case .scale:
                    target = .property("scale." + axis)
                    value = transform.scale[drag.axis]
                case .rotate:
                    target = .rotation(axis: unit)
                    value = initialAngle + drag.rotationDelta(delta)
                default: return
                }
                record([.key(path: path, target: target, time: elapsed, value: value)], group: "handle")
            } else {
                change(.transform(path: path, transform: transform), group: "handle")
            }
        }
        if finished {
            drag = nil
            dragPath = nil
            editor.endGesture()
        }
    }

    func change(_ edit: Edit, group: String? = nil) {
        change([edit], group: group)
    }

    func change(_ edits: [Edit], group: String? = nil) {
        attempt {
            if elapsed > 0 { seek(0) }
            try editor.apply(edits, group: group)
            simulation = nil
            try refresh()
        }
    }

    var frozenProfile: Bool {
        if let active = live.active, path == live.path {
            return (!hasCompiler || blockedProfile == active.request.source)
                && active.request.source != LiveVase.defaultSource
        }
        return false
    }

    func set(_ key: String, to value: Float) {
        guard let path else { return }
        if recording
            && (key.hasPrefix("material.") || key.hasPrefix("light.")
                || (key.hasPrefix("geometry.") && live.active == nil))
        {
            cameraLane = false
            record(
                [.key(path: path, target: .property(key), time: elapsed, value: value)],
                group: sliderGroup(path + "/" + key))
            return
        }
        if key.hasPrefix("system.Shaker.FinishInputs.") {
            setInput(key, value)
            return
        }
        if frozenProfile && key.hasPrefix("geometry.") { return }
        change(.set(path: path, field: key, value: value), group: sliderGroup(path + "/" + key))
        if path == live.path && key.hasPrefix("geometry.") && live.active != nil {
            compile()
        }
    }
    func undo(_ redo: Bool = false) {
        attempt {
            playing = false
            if elapsed > 0 && editor.document.animation == nil { seek(0) }
            let previous = editor.document.sources["Radius.swift"]
            cancelBuild()
            let previousScript = editor.document.sources["Scene.swift"]
            let oldFinish = editor.document.sources["Finish.swift"]
            if redo { editor.redo() } else { editor.undo() }
            if editor.document.animation == nil {
                elapsed = 0
                autoKey = false
            }
            elapsed = min(duration, elapsed)
            if oldFinish != editor.document.sources["Finish.swift"] {
                finishSource = editor.document.sources["Finish.swift"] ?? Self.defaultFinish
                finishDiagnostic = nil
                status = "Restored vase finish"
            }
            if previousScript != editor.document.sources["Scene.swift"] {
                sceneBuffer = editor.document.sources["Scene.swift"] ?? ""
                scriptDiagnostic = ""
                status = "Restored Swift scene"
            }
            try syncCodeHistory(previous: previous)
            simulation = nil
            try refresh()
        }
    }
    func add(_ geometry: Geometry, name: String) {
        var i = 1
        while scene.node(at: "model-" + String(i)) != nil { i += 1 }
        let id = "model-" + String(i)
        let node = Node(id, name: name, geometry: geometry, material: .porcelain).positioned([0.0, 1.05, 0.2])
        change(.add(parent: nil, node: node))
        select(id)
    }

    func seek(_ seconds: Float, manual: Bool = true) {
        if manual { playing = false }
        elapsed = min(duration, max(0, seconds))
        if fallingStudy && editor.document.animation == nil {
            camera = elapsed == 0 ? scene.camera : Countertop.camera(tick: Int(elapsed * 120))
        }
        attempt { try refresh() }
        if !failure.isEmpty { playing = false }
    }

    func toggle() {
        if playing {
            playing = false
            return
        }
        if elapsed >= duration { seek(0) }
        lastUpdate = ProcessInfo.processInfo.systemUptime
        playing = true
    }

    func advance() {
        guard playing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let delta = now - lastUpdate
        guard delta >= 1 / 60.0 else { return }
        lastUpdate = now
        // A keyframed pose is independent of the previous frame. Keep
        // the clock running even if the GPU skipped a frame. The impact
        // demonstration uses slow motion and bounded fixed-step catch-up.
        let increment = editor.document.animation == nil ? min(Float(delta), 0.10) * 0.32 : Float(delta)
        seek(elapsed + increment, manual: false)
        if elapsed >= duration { playing = false }
    }
}
