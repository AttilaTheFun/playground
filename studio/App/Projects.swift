import Foundation
import ShakerAutomation
import ShakerDocument
import ShakerExamples
import ShakerLive
import ShakerRendering
import ShakerScene
import SwiftUI

extension Session {
    var library: Archive {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Archive(directory: support.appendingPathComponent("Shaker Studio", isDirectory: true))
    }
    func reloadList() {
        attempt {
            versions = try library.versions()
            for name in versions.prefix(50) where versionTitles[name] == nil {
                versionTitles[name] = (try? library.open(name))?.scene.name ?? "Unreadable"
            }
        }
    }
    func markSaved() {
        savedRevision = editor.revision
        savedRadius = source
        savedFinish = finishSource
        savedScript = sceneBuffer
    }
    func saveIfNeeded() throws {
        if isDirty { try saveVersion() }
    }
    func snapshot() throws -> ShakerDocument.Document {
        var doc = editor.document
        if let active = live.active, case .vase = scene.node(at: live.path)?.geometry {
            doc.scene = try active.preview(in: scene)
        }
        if elapsed == 0 && !hasCameraTrack { doc.scene.camera = camera }
        var drafts = doc.drafts ?? [:]
        drafts["Radius.swift"] = source == (doc.sources["Radius.swift"] ?? LiveVase.defaultSource) ? nil : source
        drafts["Finish.swift"] =
            finishSource == (doc.sources["Finish.swift"] ?? Self.defaultFinish) ? nil : finishSource
        if hasScript {
            drafts["Scene.swift"] = sceneBuffer == doc.sources["Scene.swift"] ? nil : sceneBuffer
        }
        doc.drafts = drafts.isEmpty ? nil : drafts
        return doc
    }
    private func saveVersion() throws {
        let doc = try snapshot()
        let name = try library.save(doc)
        currentVersion = name
        markSaved()
        status = "Saved " + doc.scene.name
    }
    func save() {
        attempt { try saveVersion() }
    }
    func open(_ name: String) {
        attempt {
            let doc = try library.open(name)
            try replace(doc)
            currentVersion = name
            status = "Opened " + doc.scene.name
        }
    }

    func replace(_ doc: ShakerDocument.Document) throws {
        var next = try Editor(doc)
        if doc.scene.node(at: "vase") != nil { try next.select("vase") }
        let code = doc.sources["Radius.swift"] ?? LiveVase.defaultSource
        var restored = LiveVase(path: "vase")
        if doc.sources["Scene.swift"] == nil, case .vase(let vase) = doc.scene.node(at: restored.path)?.geometry,
            let samples = vase.samples
        {
            let request = try restored.request(next, source: code, rings: samples.count - 1)
            try restored.publish(request, samples: samples, in: next)
        }
        // Resolve before replacing the current project, including world transforms.
        _ = try Frame(doc.scene)
        try saveIfNeeded()
        exportTask?.cancel()
        cancelBuild()
        #if os(WASI)
            _ = profiles?.forgetScenes()
        #elseif os(macOS)
            nativeScene.clear()
        #endif
        sceneBuffer = doc.drafts?["Scene.swift"] ?? doc.sources["Scene.swift"] ?? ""
        scriptDiagnostic = ""
        compileTask?.cancel()
        currentVersion = nil
        showingCode = false
        editingFinish = false
        placement = nil
        tool = .orbit
        autoKey = false
        cameraLane = false
        filmGate = doc.scene.node(at: "seating/lounge/sofa") != nil || doc.scene.node(at: "watch/dial") != nil
        playing = false
        elapsed = 0
        live = restored
        editor = next
        source = doc.drafts?["Radius.swift"] ?? code
        finishSource = doc.drafts?["Finish.swift"] ?? doc.sources["Finish.swift"] ?? Self.defaultFinish
        finishDiagnostic = nil
        blockedFinish = doc.sources["Finish.swift"] ?? Self.defaultFinish
        blockedProfile = code == LiveVase.defaultSource ? nil : code
        camera = doc.scene.camera
        followingCamera = doc.animation?.camera != nil
        clearSimulation()
        expanded = []
        markSaved()
        try refresh()
    }
}

private func savedAt(_ name: String) -> String {
    guard let ms = Double(name.prefix(while: { $0.isNumber })) else { return "Local" }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let calendar = Calendar.current
    func digits(_ unit: Calendar.Component) -> String {
        let value = calendar.component(unit, from: date)
        return value < 10 ? "0" + String(value) : String(value)
    }
    return digits(.year) + "-" + digits(.month) + "-" + digits(.day) + "  "
        + digits(.hour) + ":" + digits(.minute) + ":" + digits(.second)
}

struct Versions: View {
    let session: Session
    @Binding var shown: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Header("Open a scene")
                Spacer()
                Action("Close") { shown = false }
            }
            Text(
                session.isDirty
                    ? "Your edits will be saved as a local version before opening."
                    : "Choose a scene or import a Shaker project."
            ).font(.system(size: 12)).foregroundColor(Ink.muted)
            HStack(spacing: 6) {
                Action("Vase") {
                    session.attempt {
                        try session.replace(Session.study())
                        session.status = "The falling vase"
                        shown = false
                    }
                }
                Action("Living room") {
                    session.attempt {
                        try session.replace(ShakerDocument.Document(LivingRoom.scene()))
                        session.status = "Sunday afternoon"
                        shown = false
                    }
                }
                Action("Watch") {
                    session.attempt {
                        try session.replace(
                            ShakerDocument.Document(PocketWatch.scene(), animation: PocketWatch.film()))
                        session.expanded = ["watch"]
                        session.status = "Meridian  ·  Five beats per second"
                        shown = false
                    }
                }
            }
            HStack(spacing: 6) {
                if session.canCompileScene {
                    Action("Swift scene") {
                        session.attempt {
                            try session.replace(ScriptExample.document)
                            session.showingCode = true
                            session.status = "Edit Scene.swift and choose Build scene"
                            shown = false
                        }
                    }
                }
                Action("Atelier") {
                    session.attempt {
                        try session.replace(Template.atelier.document())
                        session.status = "Choose Library to furnish the studio"
                        shown = false
                    }
                }
                Action("Impacts") {
                    session.attempt {
                        try session.replace(ShakerDocument.Document(Impacts.scene()))
                        session.status = "Three strikes  ·  Scrub to inspect damage"
                        shown = false
                    }
                }
                Action("Import…") {
                    shown = false
                    session.importScene()
                }
            }
            Ink.separator.frame(height: 1)
            Header("Saved versions")
            if session.versions.isEmpty {
                Text("Use Save to keep a copy on this device.").font(.system(size: 13))
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(session.versions, id: \.self) { name in
                            Button {
                                session.open(name)
                                if session.failure.isEmpty { shown = false }
                            } label: {
                                HStack {
                                    Text(session.versionTitles[name] ?? String(name.prefix(13)))
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text(savedAt(name)).font(.system(size: 11, design: .monospaced))
                                }.padding(10).background(
                                    name == session.currentVersion ? Ink.selected : Ink.raised
                                ).cornerRadius(6)
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 230)
            }
        }.padding(18).frame(maxWidth: 430).background(Ink.panel).cornerRadius(12)
            .foregroundColor(Ink.text)
    }
}
