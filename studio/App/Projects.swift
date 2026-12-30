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
        editor.markSaved()
        fileDrafts.markSaved()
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
        fileDrafts.apply(to: &doc)
        doc.storeDraft(source, for: "Radius.swift", defaultSource: LiveVase.defaultSource)
        doc.storeDraft(finishSource, for: "Finish.swift", defaultSource: Self.defaultFinish)
        if hasScript || doc.drafts?["Scene.swift"] != nil {
            doc.storeDraft(sceneBuffer, for: "Scene.swift")
        }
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
        placement = nil
        tool = .orbit
        autoKey = false
        cameraLane = false
        framing = doc.scene.node(at: "seating/lounge/sofa") != nil || doc.scene.node(at: "watch/dial") != nil ? .landscape : .fit
        playing = false
        elapsed = 0
        live = restored
        editor = next
        fileDrafts = SourceDrafts()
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

enum ScenePreset: String, CaseIterable {
    case vase = "Vase", room = "Living room", watch = "Watch", swift = "Swift scene"
    case atelier = "Atelier", impacts = "Impacts"

    // Save the original example alongside the scene. Later changes to the
    // built-in examples must not change the source in an older saved version.
    var referenceFiles: [String: String] {
        let names: Set<String>
        switch self {
        case .vase: names = ["Countertop"]
        case .room: names = ["LivingRoom", "Greenery", "Console", "Chair", "Sofa", "Lamp"]
        case .watch: names = ["PocketWatch", "WatchCase", "WatchDial", "WatchTrain"]
        case .atelier: names = ["Catalog"]
        case .impacts: names = ["Impacts"]
        case .swift: names = ["Chair", "Lamp"]
        }
        return ExampleSources.files.filter { entry in
            let name = entry.key.split(separator: "/").last.map(String.init) ?? ""
            return names.contains(String(name.dropLast(6)))
        }
    }

    @MainActor func open(in session: Session) {
        session.attempt {
            var document: ShakerDocument.Document
            switch self {
            case .vase: document = try Session.study()
            case .room: document = ShakerDocument.Document(LivingRoom.scene())
            case .watch: document = ShakerDocument.Document(PocketWatch.scene(), animation: PocketWatch.film())
            case .swift: document = ScriptExample.document
            case .atelier: document = Template.atelier.document()
            case .impacts: document = ShakerDocument.Document(Impacts.scene())
            }
            document.sources.merge(referenceFiles) { original, _ in original }
            try session.replace(document)
            if self == .watch { session.expanded = ["watch"] }
            if self == .swift { session.showingCode = true }
            session.status = switch self {
            case .vase: "The falling vase"
            case .room: "Sunday afternoon"
            case .watch: "Meridian  ·  Five beats per second"
            case .swift: "Edit Scene.swift and choose Build scene"
            case .atelier: "Choose Library to furnish the studio"
            case .impacts: "Three strikes  ·  Scrub to inspect damage"
            }
        }
    }
}

func savedAt(_ name: String) -> String {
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
    private func preset(_ scene: ScenePreset) -> some View {
        Action(scene.rawValue) {
            scene.open(in: session)
            if session.failure.isEmpty { shown = false }
        }
    }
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
                    : "Import a .shaker project, GLB model or STL in mm."
            ).font(.system(size: 12)).foregroundColor(Ink.muted)
            HStack(spacing: 6) {
                preset(.vase)
                preset(.room)
                preset(.watch)
            }
            HStack(spacing: 6) {
                if session.canCompileScene { preset(.swift) }
                preset(.atelier)
                preset(.impacts)
                Action("Import…") {
                    shown = false
                    session.importScene()
                }
            }
            Ink.separator.frame(height: 1)
            if session.usesHardware {
                Action("Play Snowshift", prominent: true) {
                    session.showSnowshift()
                    if session.showingSnowshift { shown = false }
                }
            } else {
                Text("Snowshift requires WebGPU.").font(.caption).foregroundColor(Ink.muted)
            }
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
