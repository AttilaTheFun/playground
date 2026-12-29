import Destruction
import Foundation
import Physics
import ShakerDocument
import ShakerGLTF
import ShakerOffline
import ShakerRendering
import ShakerScene
import SwiftUI

#if os(macOS)
    import AppKit
    import UniformTypeIdentifiers
#endif

enum Format: String {
    case shaker, glb, png, zip
    #if os(iOS) || os(macOS)
        case mp4
    #endif
}

private enum ExchangeError: Error {
    case unsupported, invalidFile, changedDocument
}

private func playerArchive() async throws -> Data {
    #if os(WASI)
    guard let profiles, let data = try await Data(base64Encoded: profiles.playerArchive()) else {
        throw ExchangeError.unsupported
    }
    return data
    #elseif os(iOS) || os(macOS)
    guard let url = Bundle.main.url(forResource: "ShakerPlayer", withExtension: "zip") else {
        throw ExchangeError.unsupported
    }
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    guard let size, size <= 32 * 1024 * 1024 else { throw ExchangeError.invalidFile }
    return try Data(contentsOf: url, options: .mappedIfSafe)
    #else
    throw ExchangeError.unsupported
    #endif
}

private func choose(hdr: Bool = false) async throws -> (Data, String)? {
    #if os(WASI)
        guard let profiles else { throw ExchangeError.unsupported }
        let text = try await profiles.pickDocument(hdr: hdr)
        guard !text.isEmpty else { return nil }
        guard !text.hasPrefix("!") else { throw ExchangeError.invalidFile }
        if hdr {
            guard let bytes = Data(base64Encoded: text) else { throw ExchangeError.invalidFile }
            return (bytes, "hdr")
        }
        if text.hasPrefix("glb:") || text.hasPrefix("stl:") {
            guard let bytes = Data(base64Encoded: String(text.dropFirst(4))) else { throw ExchangeError.invalidFile }
            return (bytes, String(text.prefix(3)))
        }
        return (Data(text.utf8), "shaker")
    #elseif os(macOS)
        return try await MainActor.run {
            let dialog = NSOpenPanel()
            if hdr, let type = UTType(filenameExtension: "hdr") { dialog.allowedContentTypes = [type] }
            dialog.canChooseDirectories = false
            dialog.allowsMultipleSelection = false
            guard dialog.runModal() == .OK, let url = dialog.url else { return nil }
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard let size = values.fileSize, size <= 64 * 1024 * 1024 else { throw ExchangeError.invalidFile }
            return (try Data(contentsOf: url), url.pathExtension.lowercased())
        }
    #else
        throw ExchangeError.unsupported
    #endif
}

@MainActor
private func offer(_ data: Data, as format: Format, name: String) throws -> Bool {
    #if os(WASI)
        guard profiles?.download(kind: format.rawValue, name: name, encoded: data.base64EncodedString()) == true else {
            throw ExchangeError.unsupported
        }
        return true
    #elseif os(macOS)
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = name + "." + format.rawValue
        guard dialog.runModal() == .OK, let url = dialog.url else { return false }
        try data.write(to: url, options: .atomic)
        return true
    #else
        throw ExchangeError.unsupported
    #endif
}

extension Session {
    func importLighting() {
        #if os(iOS)
        playing = false
        importingHDR = true
        pickingFile = true
        #else
        let revision = editor.revision
        let stamp = invalidated
        playing = false
        Task {
            do {
                guard let (data, _) = try await choose(hdr: true) else { return }
                let probe = try EnvironmentMap(hdr: data)
                guard invalidated == stamp, editor.revision == revision else {
                    throw ExchangeError.changedDocument
                }
                change(.environment(probe))
            } catch {
                failure = "Cannot load lighting. Choose a 2:1 Radiance HDR panorama. " + String(describing: error)
            }
        }
        #endif
    }

    func importScene() {
        #if os(iOS)
        playing = false
        importingHDR = false
        pickingFile = true
        #else
        let revision = editor.revision
        let stamp = invalidated
        playing = false
        Task {
            do {
                guard let (data, kind) = try await choose() else { return }
                guard invalidated == stamp, editor.revision == revision else {
                    throw ExchangeError.changedDocument
                }
                if kind == "glb" || kind == "stl" {
                    try addModel(data, kind: kind)
                } else {
                    let doc = try ShakerDocument.Document.read(data)
                    try replace(doc)
                    status = "Imported " + doc.scene.name
                }
                failure = ""
            } catch { failure = String(describing: error) }
        }
        #endif
    }

    func addModel(_ data: Data, kind: String) throws {
        var model: Node
        var skipped = 0
        if kind == "glb" { model = try ModelFile.glb(data) }
        else { (model, skipped) = try ModelFile.readSTL(data) }
        var number = 1
        while scene.node(at: "import-\(number)") != nil { number += 1 }
        model.id = "import-\(number)"
        // Place the model at the current view target without changing its scale.
        let sample = try Frame(ShakerScene.Scene("Import") { model })
        guard let fit = sample.focus(model.id, from: camera, aspect: 1), fit.isValid else {
            throw ModelReadError.invalid
        }
        model.transform.position += camera.target - fit.target
        var proposed = editor
        try proposed.apply([.add(parent: nil, node: model)])
        try proposed.select(model.id)
        guard try proposed.document.encoded().count <= 64 * 1024 * 1024 else { throw ModelReadError.budget }
        _ = try Frame(proposed.document.scene)
        editor = proposed
        elapsed = 0
        playing = false
        followingCamera = false
        clearSimulation()
        try refresh()
        tool = .move
        focus(aspect: Float(framing.aspect ?? 1))
        status = kind == "glb" ? "Imported static GLB · base colors only" : "Imported STL · millimetres"
        if skipped > 0 { status += " · Skipped \(skipped) zero-area faces" }
    }

    private func physicsMovie() async throws -> Data {
        var scene = try snapshot().scene
        scene.camera = camera
        var world = try PhysicsWorld(scene, systems: [FractureSystem()])
        if fallingStudy { try world.applyImpulse([1.25, 0, 0], to: "vase") }
        let steps = Int((duration * 120).rounded())
        var take = try GLTF.Recording(world.scene, steps: steps)
        for tick in 1...steps {
            try world.step()
            try take.append(world.scene)
            if tick.isMultiple(of: 8) {
                status = "Baking physics  " + String(tick) + " / " + String(steps)
                try await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        return try take.binary()
    }

    private func updateExport(_ value: Int) {
        exportPercent = value
        status = "Rendering PNG  " + String(value) + "%"
    }

    func export(_ format: Format, animated: Bool = false, trace: Bool = false) {
        guard !exporting else { return }
        playing = false
        exporting = true
        status = "Preparing " + format.rawValue.uppercased()
        failure = ""
        let view = camera
        let captured = frame
        let exportName = editor.document.exportName
        let portrait = framing == .portrait
        let short = trace ? traceHeight : 540
        let long = short * 16 / 9
        let width = portrait ? short : long
        let height = portrait ? long : short
        let options =
            trace
            ? RenderOptions(
                width: width, height: height, samples: traceSamples,
                bounces: traceBounces, workers: 4, pathTrace: true)
            : RenderOptions(width: width, height: height, samples: 4, bounces: 0, workers: 4)
        if format == .png { exportPercent = 0 }
        exportTask = Task {
            defer {
                exporting = false
                exportPercent = nil
                exportTask = nil
            }
            do {
                let data: Data
                switch format {
                #if os(iOS) || os(macOS)
                case .mp4:
                    exportPercent = 0
                    data = try await movie(width: width, height: height)
                #endif
                case .zip:
                    let presentation = try Presentation(snapshot(), framing: framing, tap: tap, sound: sound)
                    status = "Preparing interactive website"
                    let runtime = try await playerArchive()
                    try Task.checkCancellation()
                    data = try presentation.website(player: runtime)
                case .shaker: data = try snapshot().encoded()
                case .glb:
                    if animated && canShoot {
                        data = try await physicsMovie()
                    } else if animated {
                        var project = try snapshot()
                        if project.animation?.camera == nil { project.scene.camera = camera }
                        data = try GLTF.binary(project.scene, animation: project.animation)
                    } else {
                        var pose = presented
                        pose.camera = camera
                        data = try GLTF.binary(pose)
                    }
                case .png:
                    try Task.checkCancellation()
                    let renderer = try Renderer(captured, options: options)
                    let image = try await renderer.render(camera: view) { value in
                        await self.updateExport(value)
                    }
                    try Task.checkCancellation()
                    data = image.png()
                }
                try Task.checkCancellation()
                #if os(iOS)
                pendingFile = SceneFile(data: data, format: format, name: exportName)
                offeringFile = true
                status = ""
                #else
                let saved = try offer(data, as: format, name: exportName)
                status = saved ? "Exported " + format.rawValue.uppercased() : ""
                #endif
            } catch is CancellationError {
                status = "Export cancelled"
            } catch {
                failure = String(describing: error)
                status = ""
            }
        }
    }
}

struct Exports: View {
    let session: Session
    @Binding var shown: Bool
    @State private var tracing = false

    private func choices(_ label: String, _ items: [Int], _ key: ReferenceWritableKeyPath<Session, Int>)
        -> some View
    {
        HStack {
            Text(label).font(.system(size: 12)).foregroundColor(Ink.muted)
            Spacer()
            ForEach(items, id: \.self) { value in
                Action(String(value), active: session[keyPath: key] == value) {
                    session[keyPath: key] = value
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Header("Export")
                Spacer()
                Action("Close") {
                    tracing = false
                    shown = false
                }
            }
            if tracing {
                Header("Path tracing")
                choices("Short side", [270, 540, 1080], \.traceHeight)
                choices("Samples per pixel", [4, 8, 32, 64], \.traceSamples)
                choices("Bounces", [1, 2, 4], \.traceBounces)
                Text("Renders the current camera on the CPU. Start small for a quick lighting check.")
                    .font(.system(size: 12)).foregroundColor(Ink.muted)
                HStack {
                    Action("Back") { tracing = false }
                    Spacer()
                    Action("Render PNG", prominent: true) {
                        tracing = false
                        shown = false
                        session.export(.png, trace: true)
                    }.disabled(session.exporting)
                }
            } else {
                row(.shaker, "Project", "Editable project with Swift sources")
                row(.glb, "GLB", "Visible pose, materials and camera")
                if session.editor.document.animation != nil {
                    row(.glb, "Animated GLB", "Complete clip including camera motion", animated: true)
                } else if session.canShoot {
                    row(.glb, "Physics GLB", "Bake two seconds from this camera", animated: true)
                }
                row(.png, "PNG", session.framing == .portrait ? "540 × 960" : "960 × 540")
                Header("Interactive website")
                HStack {
                    Menu("Frame · " + session.framing.label) {
                        Button("Fit") { session.framing = .fit }
                        Button("Portrait") { session.framing = .portrait }
                        Button("Landscape") { session.framing = .landscape }
                    }
                    Spacer()
                    Menu("Tap · " + session.tap.rawValue) {
                        Button("Play") { session.tap = .play }
                        Button("Focus") { session.tap = .focus }
                        Button("Reset") { session.tap = .reset }
                    }
                }
                Toggle("Tap sound", isOn: Binding(get: { session.sound }, set: { session.sound = $0 }))
                row(.zip, "Export site", "Static ZIP with scene data, no Swift files. Nothing is uploaded.")
                HStack {
                    Action("Path trace") { tracing = true }
                    Text("Indirect light and mesh emitters").font(.system(size: 12)).foregroundColor(Ink.muted)
                }
            }
        }.padding(18).frame(maxWidth: 430).background(Ink.panel).cornerRadius(12).foregroundColor(Ink.text)
    }

    private func row(_ format: Format, _ label: String, _ detail: String, animated: Bool = false) -> some View {
        HStack {
            Action(label, prominent: true) {
                shown = false
                session.export(format, animated: animated)
            }.disabled(session.exporting)
            Text(detail).font(.system(size: 12)).foregroundColor(Ink.muted)
        }
    }
}
