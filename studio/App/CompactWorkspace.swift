#if os(WASI)
import Foundation
import ShakerScene
import SwiftUI

/// Use the same Session, viewport, history, inspector and library at phone
/// widths. Only the placement and number of visible panels change.
struct CompactWorkspace: View {
    let size: CGSize
    let session: Session
    let close: (() -> Void)?
    @State private var panel = 0
    private enum Dialog { case open, library, export, source }
    @State private var dialog: Dialog?
    private var presented: Binding<Bool> {
        Binding(get: { dialog != nil }, set: { if !$0 { dialog = nil } })
    }

    private var side: Bool { size.width >= 630 && size.width > size.height }

    private var editor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let close {
                    Button("‹ Projects") {
                        session.attempt {
                            try session.saveIfNeeded()
                            session.cancelBuild()
                            session.playing = false
                            _ = profiles?.unsaved(value: false)
                            close()
                        }
                    }
                }
                Spacer()
                Menu("Scene") {
                    Button("Open") {
                        session.playing = false
                        session.reloadList()
                        dialog = .open
                    }
                    Button("Save") { session.save() }
                    Button("Library") { session.playing = false; dialog = .library }
                    Button("Export") { dialog = .export }
                    if session.hasProfile || session.hasScript {
                        Button("Swift") { dialog = .source }
                    }
                    Button("Undo") { session.undo() }
                    Button("Redo") { session.undo(true) }
                }
                Menu(session.tool.label) {
                    ForEach(Tool.allCases.filter { $0 != .shoot || session.canShoot }, id: \.rawValue) { tool in
                        Button(tool.label) { session.use(tool) }
                    }
                    if session.canShoot {
                        Button(session.heavyShot ? "Use light shot" : "Use heavy shot") { session.heavyShot.toggle() }
                    }
                    Button("Focus") {
                        session.focus(aspect: Float(session.framing.aspect ?? Double(size.width / max(1, size.height))))
                    }
                    Button("Reset View") { session.resetView() }
                    Button("Zoom In") { session.zoom(0.82) }
                    Button("Zoom Out") { session.zoom(1.22) }
                    Button("Fit") { session.framing = .fit }
                    Button("16∶9") { session.framing = .landscape }
                    Button("9∶16") { session.framing = .portrait }
                }
            }.padding(.horizontal, 12).frame(height: 48).background(Ink.panel)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Viewport(session: session, showHandles: true, compact: true)
                    if session.hasTimeline {
                        HStack {
                            Button(session.playing ? "Pause" : "Play") { session.toggle() }.frame(width: 58, height: 44)
                            if session.editor.document.animation != nil {
                                Button(session.sceneKeySummary) { session.showKeys() }.font(.caption)
                            }
                            Slider(value: Binding(get: { Double(session.elapsed) }, set: { session.slideTo(Float($0)) }),
                                   in: 0...Double(session.duration)).accessibilityLabel("Playhead")
                            Text(number(session.elapsed) + " s").font(.caption)
                        }.padding(.horizontal, 10).frame(height: 48)
                    }
                    if session.placement != nil {
                        Button("Cancel placement") { session.cancelPlacement() }
                    } else if session.exporting {
                        Button("Cancel export") { session.exportTask?.cancel() }
                    } else if !session.failure.isEmpty || !side {
                        Text(session.failure.isEmpty ? (session.status.isEmpty ? session.scene.name : session.status) : session.failure)
                            .font(.caption).foregroundColor(session.failure.isEmpty ? Ink.muted : Ink.amber)
                            .lineLimit(2).padding(4)
                    }
                    if !side && panel != 0 {
                        contents.frame(height: min(360, size.height * 0.4))
                    }
                }
                if side && panel != 0 { contents.frame(width: 282) }
            }
            Picker("Panel", selection: $panel) {
                Text("View").tag(0)
                Text("Objects").tag(1)
                Text("Inspector").tag(2)
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12).frame(height: 50)
        }
        .background(Ink.backdrop).foregroundColor(Ink.text)
    }

    var body: some View {
        Group {
            switch dialog {
            case .open:
                ScrollView { Versions(session: session, shown: presented) }
            case .library:
                ScrollView { AssetBrowser(session: session, shown: presented, compact: true) }
            case .export:
                ScrollView { Exports(session: session, shown: presented) }
            case .source:
                VStack {
                    Button("Done") { dialog = nil }
                    if session.hasScript { ScriptPanel(session: session) }
                    else { CodePanel(session: session) }
                }.background(Ink.panel)
            case nil: editor
            }
        }.background(Ink.backdrop).foregroundColor(Ink.text)
    }

    @ViewBuilder private var contents: some View {
        if panel == 1 { Hierarchy(session: session) }
        else { Inspector(session: session) }
    }
}
#endif
