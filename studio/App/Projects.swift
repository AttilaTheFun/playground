import Foundation
import ShakerDocument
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
    func save() {
        attempt {
            var doc = editor.document
            if let active = live.active, case .vase = scene.node(at: live.path)?.geometry {
                doc.scene = try active.preview(in: scene)
            }
            if elapsed == 0 { doc.scene.camera = camera }
            let name = try library.save(doc)
            versions = try library.versions()
            currentVersion = name
            status = "Saved " + doc.scene.name
        }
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
        compileTask?.cancel()
        playing = false
        elapsed = 0
        live = LiveVase(path: "vase")
        editor = next
        source = doc.sources["Radius.swift"] ?? LiveVase.defaultSource
        camera = doc.scene.camera
        clearSimulation()
        expanded = []
        try refresh()
    }
}

struct Versions: View {
    let session: Session
    @Binding var shown: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Header("Saved versions")
                Spacer()
                Action("Close") { shown = false }
            }
            if session.versions.isEmpty {
                Text("Use Save to keep a copy on this device.").font(.system(size: 13))
            } else {
                Text("Opening a version replaces your current edits.").font(.system(size: 12)).foregroundColor(
                    Ink.muted)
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
                                    Text(String(name.prefix(13))).font(.system(size: 11, design: .monospaced))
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
