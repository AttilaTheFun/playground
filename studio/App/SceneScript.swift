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
    private func compileSceneSource(_ text: String) async throws -> String {
        guard let profiles else { return "!Scene compiler unavailable" }
        return try await profiles.buildScene(source: text)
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

    func cancelBuild() {
        guard buildingScene else { return }
        buildingScene = false
        compileTask?.cancel()
        #if os(WASI)
            _ = profiles?.cancelScene()
        #endif
        status = "Cancelled scene build"
    }

    func buildScene() {
        #if os(WASI)
            guard canCompileScene, hasScript, !buildingScene else { return }
            playing = false
            scriptDiagnostic = ""
            status = "Building Scene.swift locally"
            let source = sceneBuffer
            let revision = editor.revision
            buildingScene = true
            compileTask = Task { [weak self] in
                do {
                    let response = try await compileSceneSource(source)
                    guard !Task.isCancelled, let self else { return }
                    self.buildingScene = false
                    guard self.editor.revision == revision, self.sceneBuffer == source else {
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
                    try candidate.apply([.rebuild(scene: result.scene, swift: source)])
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
                    self.status = "Built Scene.swift  ·  " + result.scene.name
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.buildingScene = false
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
