#if os(iOS) || os(macOS)
import ShakerDocument
import SwiftUI

extension Tool {
    var symbol: String {
        switch self {
        case .orbit: "rotate.3d"
        case .pan: "hand.draw"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: "rotate.right"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .shoot: "scope"
        }
    }
}

struct ViewportTools: View {
    @Bindable var session: Session
    let size: CGSize

    private var tools: [Tool] { Tool.allCases.filter { $0 != .shoot || session.canShoot } }

    private var camera: some View {
        Menu {
            Button("Focus Selection", systemImage: "viewfinder") {
                session.focus(aspect: Float(session.framing.aspect ?? Double(size.width / max(1, size.height))))
            }.disabled(session.path == nil)
            Button("Reset View", systemImage: "arrow.counterclockwise") { session.resetView() }
            Divider()
            Button("Zoom In", systemImage: "plus.magnifyingglass") { session.zoom(0.82) }
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { session.zoom(1.22) }
            Picker("Framing", selection: $session.framing) {
                ForEach(ShakerDocument.Presentation.Framing.allCases, id: \.self) { frame in
                    Text(frame.label).tag(frame)
                }
            }
            if session.hasGPU { Toggle("CPU Preview", isOn: $session.software) }
        } label: {
            Label("Camera", systemImage: "video").labelStyle(.iconOnly).frame(minWidth: tapSize, minHeight: tapSize)
        }.fixedSize().help("Camera controls")
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                if size.width >= tapSize * CGFloat(tools.count + 1) + 52 {
                    ForEach(tools, id: \.rawValue) { tool in
                        Button { session.use(tool) } label: {
                            Label(tool.label, systemImage: tool.symbol)
                                .labelStyle(.iconOnly)
                                .frame(minWidth: tapSize, minHeight: tapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(session.tool == tool ? Color.accentColor : Color.primary)
                        .accessibilityAddTraits(session.tool == tool ? .isSelected : [])
                        .help(tool.label)
                    }
                } else {
                    Menu {
                        ForEach(tools, id: \.rawValue) { tool in
                            Button(tool.label, systemImage: tool.symbol) { session.use(tool) }
                        }
                    } label: {
                        Label(session.tool.label, systemImage: session.tool.symbol).frame(minHeight: tapSize)
                    }
                }
                Divider().frame(height: 18)
                camera
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 6).background(.regularMaterial, in: Capsule())
            if let placement = session.placement {
                Button("Cancel placing " + placement.asset.title, role: .cancel) { session.cancelPlacement() }
                    .buttonStyle(.borderedProminent)
            } else if session.tool == .shoot {
                Picker("Projectile", selection: $session.heavyShot) {
                    Text("6 g").tag(false)
                    Text("40 g").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 160)
                .background(.regularMaterial, in: Capsule())
            }
            Spacer(minLength: 0)
        }.padding(.top, 8)
    }
}

private var tapSize: CGFloat {
    #if os(iOS)
        44
    #else
        32
    #endif
}

struct PlaybackBar: View {
    @Bindable var session: Session
    var body: some View {
        HStack(spacing: 6) {
            Button { session.seek(0) } label: {
                Label("Start", systemImage: "backward.end.fill").frame(minWidth: tapSize, minHeight: tapSize).contentShape(Rectangle())
            }
            Button { session.toggle() } label: {
                Label(session.playing ? "Pause" : "Play", systemImage: session.playing ? "pause.fill" : "play.fill")
                    .frame(minWidth: tapSize, minHeight: tapSize).contentShape(Rectangle())
            }
            VStack(spacing: 1) {
                if session.editor.document.animation != nil { KeyMarkers(session: session).frame(height: 8) }
                Slider(value: Binding(get: { Double(session.elapsed) }, set: { session.slideTo(Float($0)) }),
                       in: 0...Double(session.duration))
                    .accessibilityLabel("Playhead")
                    .accessibilityValue(number(session.elapsed) + " seconds")
            }.frame(maxWidth: .infinity)
            Text(number(session.elapsed) + " s").monospacedDigit().font(.caption)
            if session.editor.document.animation != nil {
                Menu {
                    if session.hasCameraTrack {
                        Toggle("Follow Camera", isOn: Binding(get: { session.followingCamera }, set: { _ in session.toggleCamera() }))
                    }
                    Toggle("Auto Key", isOn: Binding(get: { session.autoKey }, set: {
                        session.playing = false
                        session.autoKey = $0
                        session.cameraLane = false
                    }))
                    Button("Key Camera") { session.recordView() }
                    Toggle("Camera Track", isOn: $session.cameraLane)
                    let times = session.keyTimes
                    Text(session.sceneKeySummary)
                    if times.isEmpty && (session.firstAnimatedPath != nil || session.hasCameraTrack) {
                        Button("Find Keys") { session.showKeys() }
                    }
                    Text((session.cameraLane ? "Camera" : "Selection") + " · " + String(times.count))
                    Button("Previous Key") { if let t = times.last(where: { $0 < session.elapsed }) { session.seek(t) } }
                        .disabled(!times.contains { $0 < session.elapsed })
                    Button("Next Key") { if let t = times.first(where: { $0 > session.elapsed }) { session.seek(t) } }
                        .disabled(!times.contains { $0 > session.elapsed })
                    Button("Delete Key", role: .destructive) { session.deleteAtPlayhead() }
                        .disabled(!times.contains(session.elapsed))
                } label: { Label("Keyframes", systemImage: session.recording ? "diamond.fill" : "diamond").frame(minWidth: tapSize, minHeight: tapSize) }
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        #if os(iOS)
        .controlSize(.large)
        #endif
        .padding(.horizontal, 14).frame(minHeight: tapSize + 12)
    }
}
#endif
