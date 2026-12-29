import Foundation
import Furniture
import ShakerDocument
import ShakerRendering
import ShakerScene
import SwiftUI

enum ScriptExample {
    static let source = """
        import Furniture
        import ShakerScene

        func makeScene() -> Scene {
            Scene("Reading room", camera: Camera(eye: [1.4, 1.2, 3.1], target: [0, 0.68, 0])) {
                Chair(upholstery: .spruce).positioned([-0.4, 0, 0])
                FloorLamp().positioned([0.42, 0, -0.24])
                Node("floor", geometry: .box(size: [12, 0.1, 12])).oak().positioned([0, -0.05, 0])
                Node("key", light: Light(.sun, intensity: 2.3)).rotated(0.7, around: [1, 0, 1])
            }
        }
        """
    static let inputs = """
        import ShakerScene
        import Physics
        import Destruction

        func makeScene(_ inputs: SceneInputs) -> Scene {
            @Editable("height", "Height", 0.18...0.8, in: inputs) var height: Float = 0.42
            @Editable("count", "Vessels", 1...7, unit: "", step: 1, in: inputs) var count: Float = 3
            @Editable("weight", "Weight", 0.1...3, unit: "kg", in: inputs) var weight: Float = 0.65
            return Scene("Stoneware", camera: Camera(eye: [0.4, 1.1, 2.4], target: [0, 0.28, 0])) {
                for i in 0..<Int(count) {
                    Vase(height: height).identified("pot-\\(i)").physical(mass: weight)
                        .destructible(health: 60).positioned([(Float(i) - (count - 1) / 2) * 0.37, 0, 0])
                }
                Node("floor", geometry: .box(size: [20, 0.1, 20])).oak().positioned([0, -0.05, 0]).collider()
                Node("key", light: Light(.sun, intensity: 2.3)).rotated(0.7, around: [1, 0, 1])
            }
        }
        """

    static var document: ShakerDocument.Document {
        // Opening the template works without compiling or running any code.
        let scene = ShakerScene.Scene("Reading room", camera: Camera(eye: [1.4, 1.2, 3.1], target: [0, 0.68, 0])) {
            Chair(upholstery: .spruce).positioned([-0.4, 0, 0])
            FloorLamp().positioned([0.42, 0, -0.24])
            Node("floor", geometry: .box(size: [12, 0.1, 12])).oak().positioned([0, -0.05, 0])
            Node("key", light: Light(.sun, intensity: 2.3)).rotated(0.7, around: [1, 0, 1])
        }
        return ShakerDocument.Document(scene, sources: ["Scene.swift": source])
    }
}

#if os(WASI) || os(macOS)
    private struct BuildInputs: Encodable {
        var values: [String: Float] = [:]
        var previous: [Field] = []
    }
    extension Session {
        fileprivate func compileSceneSource(_ text: String, values: BuildInputs, reuse: Bool) async throws
            -> String
        {
            let json = String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
            #if os(macOS)
                return try await nativeScene.evaluate(text, values: json, reuse: reuse)
            #else
                guard let profiles else { return "!Scene compiler unavailable" }
                return try await profiles.buildScene(source: text, values: json, reuse: reuse)
            #endif
        }
    }
#endif

extension Session {
    var canCompileScene: Bool {
        #if os(WASI)
            profiles?.sceneCompiler() == true
        #elseif os(macOS)
            StudioSceneCompiler.compile != nil
        #else
            false
        #endif
    }

    var inputsReady: Bool {
        #if os(WASI)
            guard let code = editor.document.sources["Scene.swift"] else { return false }
            return profiles?.sceneReady(source: code) == true
        #elseif os(macOS)
            guard let code = editor.document.sources["Scene.swift"] else { return false }
            return nativeScene.ready(code)
        #else
            return false
        #endif
    }

    func adjust(_ field: Field, value: Float) {
        guard inputsReady, field.accepts(value), !buildingScene || adjustingInputs else { return }
        var overrides = suggestedInputs
        overrides[field.id] = value
        cancelBuild()
        suggestedInputs = overrides
        buildScene(group: sliderGroup("inputs/" + field.id))
    }

    func cancelBuild() {
        guard buildingScene else { return }
        buildingScene = false
        adjustingInputs = false
        suggestedInputs = [:]
        compileTask?.cancel()
        #if os(WASI)
            _ = profiles?.cancelScene()
        #elseif os(macOS)
            nativeScene.cancel()
        #endif
        status = "Cancelled scene build"
    }

    /// Check the merged pose including editor-only nodes and active keys
    /// before handing a new generation to the viewport.
    func publishScript(_ scene: ShakerScene.Scene, source: String, group: String?, reset: Bool) throws {
        var candidate = editor
        let edit: ShakerDocument.Edit =
            reset
            ? .rebuild(scene: scene, swift: source)
            : .reconcile(scene: scene, swift: source)
        try candidate.apply([edit], group: group)
        let resolved = candidate.document.scene
        _ = try Frame(resolved)
        let time: Float = candidate.document.animation == nil ? 0 : elapsed
        if candidate.document.animation != nil { _ = try Frame(candidate.document.pose(at: time)) }
        let useCamera = camera == self.scene.camera || resolved.camera != self.scene.camera
        editor = candidate
        if useCamera { camera = resolved.camera }
        playing = false
        elapsed = time
        placement = nil
        clearSimulation()
        try refresh()
        failure = ""
    }

    func buildScene(group: String? = nil, reset: Bool = false) {
        #if os(WASI) || os(macOS)
            guard canCompileScene, hasScript, !buildingScene else { return }
            playing = false
            let reuse = group != nil
            adjustingInputs = reuse
            if !reuse { scriptDiagnostic = "" }
            status = reuse ? "Updating inputs" : "Building Scene.swift locally"
            let buffer = sceneBuffer
            let saved = editor.document.sources["Scene.swift"] ?? ""
            let source = reuse ? saved : buffer
            var values = BuildInputs()
            if !reset {
                if source == saved {
                    for field in scene.inputs ?? [] {
                        values.values[field.id] = suggestedInputs[field.id] ?? field.value
                    }
                } else {
                    values.previous = scene.inputs ?? []
                }
            }
            let revision = editor.revision
            buildingScene = true
            compileTask = Task { [weak self] in
                do {
                    if reuse { try await Task.sleep(nanoseconds: 18_000_000) }
                    guard let response = try await self?.compileSceneSource(source, values: values, reuse: reuse),
                        !Task.isCancelled, let self
                    else { return }
                    self.buildingScene = false
                    self.adjustingInputs = false
                    self.suggestedInputs = [:]
                    guard self.editor.revision == revision, self.sceneBuffer == buffer else {
                        self.status = "Scene edited during build. Build again to apply."
                        return
                    }
                    guard !response.hasPrefix("!") else {
                        self.scriptDiagnostic = String(response.dropFirst()).replacingOccurrences(
                            of: "App.swift:", with: "Scene.swift:")
                        self.status = "Build failed  ·  Kept last working scene"
                        return
                    }
                    let result = try ShakerDocument.Document.read(Data(response.utf8))
                    try self.publishScript(result.scene, source: source, group: group, reset: reset)
                    #if os(WASI)
                        _ = profiles?.acceptScene()
                    #elseif os(macOS)
                        self.nativeScene.accept(source)
                    #endif
                    self.status = (reuse ? "Updated inputs  ·  " : "Built Scene.swift  ·  ") + result.scene.name
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.buildingScene = false
                    self.adjustingInputs = false
                    self.suggestedInputs = [:]
                    self.scriptDiagnostic = String(describing: error)
                    self.status = "Build failed  ·  Kept last working scene"
                }
            }
        #endif
    }
}

struct ScriptPanel: View {
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Header("Scene.swift")
                Spacer()
                if session.canCompileScene {
                    if session.editor.document.generatedScene == nil {
                        Text("First build replaces the scene.").font(.system(size: 11)).foregroundColor(Ink.muted)
                    } else if !session.buildingScene {
                        Action("Reset to Swift") { session.buildScene(reset: true) }
                    }
                    if !session.buildingScene && session.sceneBuffer == ScriptExample.source {
                        Action("Inputs") { session.sceneBuffer = ScriptExample.inputs }
                    }
                    if session.buildingScene {
                        Action("Cancel build") { session.cancelBuild() }
                    } else {
                        Action("Build scene", prominent: true) { session.buildScene() }
                    }
                } else {
                    Text("Source preview").font(.system(size: 11)).foregroundColor(Ink.muted)
                }
            }
            if !session.scriptDiagnostic.isEmpty {
                Text(session.scriptDiagnostic).font(.system(size: 11, design: .monospaced)).foregroundColor(
                    Ink.amber
                ).lineLimit(3)
            }
            if session.canCompileScene {
                TextEditor(
                    text: Binding(
                        get: { session.sceneBuffer },
                        set: {
                            session.cancelBuild()
                            session.sceneBuffer = $0
                            session.scriptDiagnostic = ""
                        })
                ).font(.system(size: 12, design: .monospaced)).foregroundColor(Ink.text)
            } else {
                ScrollView {
                    Text(session.sceneBuffer).font(.system(size: 12, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: .infinity)
            }
        }.padding(12).background(Ink.panel)
    }
}
