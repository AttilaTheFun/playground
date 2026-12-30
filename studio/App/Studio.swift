import Foundation
import Isomer
import Metal
import ShakerGeometry
import ShakerMetal
import ShakerRendering
import SwiftUI

#if os(macOS)
    import AppKit
    import Combine
#endif

@MainActor
final class Display {
    private var device: (any MTLDevice)?
    private var viewport: MetalViewport?
    private var uploaded: UInt64?
    func draw(_ frame: MetalViewFrame, session: Session) throws {
        if device !== frame.device || viewport?.format != frame.texture.pixelFormat {
            viewport = try MetalViewport(device: frame.device, format: frame.texture.pixelFormat)
            device = frame.device
            uploaded = nil
        }
        guard let viewport else { return }
        session.advance()
        if uploaded != session.invalidated {
            try viewport.update(session.frame, selection: session.path)
            uploaded = session.invalidated
        }
        guard let command = frame.commandQueue.makeCommandBuffer() else { throw ViewportError.pass }
        try viewport.encode(
            camera: session.camera, target: frame.texture, pass: frame.currentRenderPassDescriptor,
            command: command)
        command.present(frame.currentDrawable)
        command.commit()
    }
}

enum Ink {
    #if os(macOS) || os(iOS)
    static let backdrop = Color.clear
    static let panel = Color.clear
    static let raised = Color.secondary.opacity(0.09)
    static let separator = Color.secondary.opacity(0.25)
    static let text = Color.primary
    static let muted = Color.secondary
    static let accent = Color.accentColor
    static let selected = Color.accentColor.opacity(0.15)
    static let green = Color.green
    static let amber = Color.orange
    #else
    static let backdrop = Color(red: 0.064, green: 0.070, blue: 0.084)
    static let panel = Color(red: 0.103, green: 0.111, blue: 0.132)
    static let raised = Color(red: 0.15, green: 0.163, blue: 0.194)
    static let separator = Color(red: 0.20, green: 0.21, blue: 0.25)
    static let text = Color(red: 0.94, green: 0.95, blue: 0.98)
    static let muted = Color(red: 0.62, green: 0.657, blue: 0.72)
    static let accent = Color(red: 0.48, green: 0.76, blue: 1)
    static let selected = Color(red: 0.14, green: 0.235, blue: 0.335)
    static let green = Color(red: 0.43, green: 0.86, blue: 0.67)
    static let amber = Color(red: 1, green: 0.72, blue: 0.35)
    #endif
    static func axis(_ i: Int) -> Color {
        i == 0 ? Color(red: 1, green: 0.42, blue: 0.43) : i == 1 ? green : accent
    }
}

struct Action: View {
    let name: String
    var active = false
    var prominent = false
    let perform: () -> Void
    init(_ name: String, active: Bool = false, prominent: Bool = false, perform: @escaping () -> Void) {
        self.name = name
        self.active = active
        self.prominent = prominent
        self.perform = perform
    }
    var body: some View {
        #if os(macOS) || os(iOS)
        if prominent || active {
            Button(name, action: perform).buttonStyle(.borderedProminent)
        } else {
            Button(name, action: perform).buttonStyle(.bordered)
        }
        #else
        Button(action: perform) {
            Text(name).font(.system(size: 12, weight: .semibold))
                .foregroundColor(prominent ? Ink.backdrop : active ? Ink.accent : Ink.text)
                .lineLimit(1).padding(.horizontal, 10).frame(height: 29)
                .background(prominent ? Ink.accent : active ? Ink.selected : Ink.raised)
                .cornerRadius(6)
        }.buttonStyle(.plain)
        #endif
    }
}

struct Header: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        #if os(macOS) || os(iOS)
        Text(text).font(.headline)
        #else
        Text(text.uppercased()).font(.system(size: 10, weight: .bold))
            .foregroundColor(Ink.muted)
        #endif
    }
}

#if os(WASI)
struct Workspace: View {
    let width: CGFloat
    let session: Session
    let close: (() -> Void)?
    @State private var showNavigator = true
    @State private var showInspector = true
    @State private var showVersions = false
    @State private var showExport = false
    @State private var showLibrary = false

    var body: some View {
        let wide = width >= 970
        let regular = width >= 720
        let centerWidth =
            width - (wide && showNavigator ? 215 : 0) - (regular && showInspector ? (wide ? 276 : 238) : 0)
        let keyControls = centerWidth >= 475 && session.editor.document.animation != nil
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let close {
                    Action("‹ Projects") {
                        session.attempt {
                            session.cancelBuild()
                            try session.saveIfNeeded()
                            session.playing = false
                            #if os(WASI)
                                _ = profiles?.unsaved(value: false)
                            #endif
                            close()
                        }
                    }
                }
                Text("◈").font(.system(size: 24, weight: .bold)).foregroundColor(Ink.accent)
                Text("Shaker").font(.system(size: 17, weight: .bold))
                if regular {
                    Text("/").foregroundColor(Ink.muted).padding(.horizontal, 4)
                    Text(session.scene.name + (session.isDirty ? " •" : "")).font(
                        .system(size: 14, weight: .medium)
                    ).lineLimit(1)
                }
                Spacer()
                if regular {
                    Action("Open") {
                        session.reloadList()
                        showVersions = true
                    }
                    Action("Save", prominent: true) { session.save() }
                    if let percent = session.exportPercent {
                        Action("Cancel " + String(percent) + "%") { session.exportTask?.cancel() }
                    } else {
                        Action("Export") { showExport = true }
                    }
                }
                if wide {
                    Action("Library") {
                        session.playing = false
                        showLibrary = true
                    }
                    Action("Scene", active: showNavigator) { showNavigator.toggle() }
                }
                Action("Swift", active: session.showingCode) { session.showingCode.toggle() }
                if regular { Action("Inspector", active: showInspector) { showInspector.toggle() } }
                Action("↶") { session.undo() }.disabled(!session.editor.canUndo)
                Action("↷") { session.undo(true) }.disabled(!session.editor.canRedo)
            }.padding(.horizontal, 16).frame(height: 52).background(Ink.panel)
            Ink.separator.frame(height: 1)
            HStack(spacing: 1) {
                if wide && showNavigator { Hierarchy(session: session).frame(width: 214) }
                VStack(spacing: 1) {
                    Viewport(session: session, showHandles: !showLibrary && !showVersions && !showExport)
                    if session.showingCode {
                        ProjectSources(session: session).frame(height: 264)
                    }
                    if session.hasTimeline {
                        Timeline(session: session, keyControls: keyControls).frame(height: keyControls ? 134 : 85)
                    }
                }
                if regular && showInspector { Inspector(session: session).frame(width: wide ? 275 : 237) }
            }
            HStack(spacing: 10) {
                Circle().fill(session.failure.isEmpty ? Ink.green : Ink.amber).frame(width: 6, height: 6)
                Text(
                    session.failure.isEmpty
                        ? session.status.isEmpty
                            ? (session.usesHardware ? "Metal" : "CPU preview") : session.status
                        : session.failure
                )
                .lineLimit(1).foregroundColor(session.failure.isEmpty ? Ink.muted : Ink.amber)
                Spacer()
                Text(String(session.frame.objects.count) + " meshes")
                Text(String(session.triangleCount) + " triangles")
            }.font(.system(size: 11)).padding(.horizontal, 14).frame(height: 25)
                .foregroundColor(Ink.muted).background(Ink.backdrop)
        }.background(Ink.backdrop).foregroundColor(Ink.text)
            .overlay {
                if showLibrary {
                    ZStack {
                        Color.black.opacity(0.5).onTapGesture { showLibrary = false }
                        AssetBrowser(session: session, shown: $showLibrary)
                    }
                } else if showExport {
                    ZStack {
                        Color.black.opacity(0.5).onTapGesture { showExport = false }
                        Exports(session: session, shown: $showExport)
                    }
                } else if showVersions {
                    ZStack {
                        Color.black.opacity(0.5).onTapGesture { showVersions = false }
                        Versions(session: session, shown: $showVersions)
                    }
                }
            }
    }
}

#endif

/// Own the editing session across transitions to the Swift project list.
/// The first visit creates the preview lazily. No Metal resources live here.
@MainActor
public final class StudioProject {
    fileprivate var session: Session?
    fileprivate let editor: EditorView?
    public typealias EditorView = @MainActor (Binding<String>, String) -> AnyView
    public init(editor: EditorView? = nil) { self.editor = editor }
}

public struct StudioRoot: View {
    private let project: StudioProject?
    private let close: (() -> Void)?
    public init(project: StudioProject? = nil, close: (() -> Void)? = nil) {
        self.project = project
        self.close = close
    }
    @State private var session: Session?
    @State private var error = ""
    public var body: some View {
        Group {
            if let session, session.showingSnowshift {
                SnowshiftView { session.showingSnowshift = false }
            } else if let session {
                #if os(WASI)
                if session.inPlayer {
                    Player(session: session)
                } else {
                    GeometryReader { geo in
                        if geo.size.width < 970 || geo.size.height < 500 {
                            CompactWorkspace(size: geo.size, session: session, close: close)
                        } else {
                            Workspace(width: geo.size.width, session: session, close: close)
                        }
                    }
                        .onChange(of: session.isDirty) { dirty in
                            _ = profiles?.unsaved(value: dirty)
                        }
                }
                #else
                AppleWorkspace(session: session)
                    .onDisappear { session.leaveWorkspace() }
                    #if os(macOS)
                        .onReceive(
                            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
                        ) { _ in
                            session.leaveWorkspace()
                        }
                    #endif
                #endif
            } else if !error.isEmpty {
                Text(error)
            } else {
                ProgressView()
            }
        }.task {
            guard session == nil else { return }
            do {
                let next = try project?.session ?? Session()
                #if os(WASI)
                if let profiles, !profiles.viewerMode().isEmpty {
                    try await next.preparePlayer(profiles.viewerMode())
                }
                #endif
                next.sourceEditor = project?.editor
                project?.session = next
                session = next
            } catch { self.error = String(describing: error) }
        }
        #if os(WASI)
        .preferredColorScheme(.dark)
        #endif
    }
}
