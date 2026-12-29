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

#if os(WASI)
    private func compileSceneSource(_ text: String, values: [String: Float], reuse: Bool) async throws -> String {
        guard let profiles else { return "!Scene compiler unavailable" }
        let json = String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        return try await profiles.buildScene(source: text, values: json, reuse: reuse)
    }
#endif

extension Session {
    var canCompileScene: Bool {
        #if os(WASI)
            profiles?.sceneCompiler() == true
        #else
            false
        #endif
    }

    var inputsReady: Bool {
        #if os(WASI)
            guard let code = editor.document.sources["Scene.swift"] else { return false }
            return profiles?.sceneReady(source: code) == true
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
        #endif
        status = "Cancelled scene build"
    }

    func buildScene(group: String? = nil) {
        #if os(WASI)
            guard canCompileScene, hasScript, !buildingScene else { return }
            playing = false
            let reuse = group != nil
            adjustingInputs = reuse
            if !reuse { scriptDiagnostic = "" }
            status = reuse ? "Updating inputs" : "Building Scene.swift locally"
            let buffer = sceneBuffer
            let saved = editor.document.sources["Scene.swift"] ?? ""
            let source = reuse ? saved : buffer
            var values: [String: Float] = [:]
            if source == saved {
                for field in scene.inputs ?? [] { values[field.id] = suggestedInputs[field.id] ?? field.value }
            }
            let revision = editor.revision
            buildingScene = true
            compileTask = Task { [weak self] in
                do {
                    if reuse { try await Task.sleep(nanoseconds: 18_000_000) }
                    let response = try await compileSceneSource(source, values: values, reuse: reuse)
                    guard !Task.isCancelled, let self else { return }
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
                    var candidate = self.editor
                    try candidate.apply([.rebuild(scene: result.scene, swift: source)], group: group)
                    _ = try Frame(result.scene)
                    let useCamera = self.camera == self.scene.camera || result.scene.camera != self.scene.camera
                    self.editor = candidate
                    if useCamera { self.camera = result.scene.camera }
                    self.playing = false
                    self.elapsed = 0
                    self.placement = nil
                    self.clearSimulation()
                    try self.refresh()
                    self.failure = ""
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
                    Text("Rebuild replaces the scene. Undo restores it.").font(.system(size: 11)).foregroundColor(
                        Ink.muted)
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
