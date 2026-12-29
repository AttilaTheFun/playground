import Foundation
import Isomer
import ShakerGeometry
import ShakerRendering
import SwiftUI

func number(_ value: Float, decimals: Int = 2) -> String {
    let places = max(0, min(5, decimals))
    var multiplier = 1
    for _ in 0..<places { multiplier *= 10 }
    guard let units = Int(exactly: (abs(value) * Float(multiplier)).rounded()) else { return "—" }
    let whole = (value < 0 && units != 0 ? "-" : "") + String(units / multiplier)
    if places == 0 { return whole }
    let digits = String(units % multiplier)
    return whole + "." + String(repeating: "0", count: max(0, places - digits.count)) + digits
}

struct Viewport: View {
    let session: Session
    let showHandles: Bool
    var compact = false
    var body: some View {
        GeometryReader { geo in
            let gate = session.framing.aspect.map { CGFloat($0) }
            let h = gate.map { min(geo.size.height, geo.size.width / $0) } ?? geo.size.height
            let w = gate.map { h * $0 } ?? geo.size.width
            CanvasView(session: session, showHandles: showHandles, dimensions: CGSize(width: w, height: h), compact: compact)
                .frame(width: geo.size.width, height: geo.size.height)
                .overlay(alignment: .topTrailing) {
                    if session.waitingForPreview {
                        Text("Rendering…").font(.caption).foregroundColor(.white)
                            .padding(7).background(Color.black.opacity(0.75)).cornerRadius(8).padding(8)
                            .allowsHitTesting(false)
                    }
                }
                #if os(iOS) || os(macOS)
                .overlay {
                    ViewportTools(session: session, size: geo.size)
                }
                #endif
        }
    }
}

private struct CanvasView: View {
    let session: Session
    let showHandles: Bool
    let dimensions: CGSize
    let compact: Bool
    @State private var display = Display()
    #if os(macOS)
    @State private var lastMagnification = 1.0
    #endif
    @State private var fault = ""

    var body: some View {
        let size = Point2(Float(dimensions.width), Float(dimensions.height))
        let aspect = size.x / max(1, size.y)
        return ZStack {
            if fault.isEmpty {
                Group {
                    if session.usesHardware {
                        MetalView { target in
                            do { try display.draw(target, session: session) } catch {
                                fault = String(describing: error)
                            }
                        }
                    } else {
                        SoftwarePreview(session: session, size: dimensions)
                    }
                }
                .frame(width: dimensions.width, height: dimensions.height)
                .contentShape(Rectangle())
                #if os(iOS)
                .overlay { ViewportTouch(session: session) }
                #else
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { event in
                        navigate(event, size, false)
                    }.onEnded { event in
                        navigate(event, size, true)
                    })
                #if os(macOS)
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    session.zoom(Float(lastMagnification / value.magnification))
                    lastMagnification = value.magnification
                }.onEnded { _ in lastMagnification = 1 })
                #endif
                #endif
                #if os(iOS) || os(macOS)
                .onChange(of: dimensions) { session.endNavigation() }
                #else
                .onChange(of: dimensions) { _ in session.endNavigation() }
                #endif
                .onDisappear { session.endNavigation() }
            } else {
                Text(fault).foregroundColor(Ink.amber)
            }
            ForEach(showHandles ? session.handles(viewport: size) : [], id: \.axis) { handle in
                HandleControl(session: session, handle: handle).allowsHitTesting(false)
            }
            #if os(WASI)
            if !session.inPlayer && !compact {
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    ForEach(Tool.allCases, id: \.rawValue) { tool in
                        if tool != .shoot || session.canShoot {
                            Action(tool.label, active: session.tool == tool) { session.use(tool) }
                        }
                    }
                }.padding(5).background(Ink.panel.opacity(0.95)).cornerRadius(10)
                if let item = session.placement {
                    HStack(spacing: 8) {
                        Text("Place " + item.asset.title).font(.system(size: 12, weight: .semibold)).padding(
                            .leading, 9)
                        Action("Cancel") { session.cancelPlacement() }
                    }.padding(5).background(Ink.panel.opacity(0.95)).cornerRadius(10).padding(.top, 4)
                }
                if session.tool == .shoot {
                    HStack(spacing: 3) {
                        Action("Light · 6 g", active: !session.heavyShot) { session.heavyShot = false }
                        Action("Heavy · 40 g", active: session.heavyShot) { session.heavyShot = true }
                    }.padding(5).background(Ink.panel.opacity(0.95)).cornerRadius(10).padding(.top, 4)
                }
                Spacer()
                HStack {
                    if dimensions.width > 380 {
                        Text(session.path ?? "Perspective").font(.system(size: 11, weight: .medium))
                            .lineLimit(1).padding(.horizontal, 10).frame(height: 28)
                            .background(Ink.panel.opacity(0.88)).cornerRadius(6)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        if dimensions.width > 530 {
                            Menu(session.framing.label) {
                                Button("Fit") { session.framing = .fit }
                                Button("16∶9") { session.framing = .landscape }
                                Button("9∶16") { session.framing = .portrait }
                            }
                        }
                        if session.hasGPU && dimensions.width > 495 {
                            Action(session.software ? "Metal" : "Trace", active: session.software) {
                                session.software.toggle()
                                session.status = session.software ? "CPU preview" : "Metal"
                            }
                        }
                        Action("−") { session.zoom(1.22) }
                        Action("+") { session.zoom(0.82) }
                        Action("Focus") { session.focus(aspect: aspect) }
                        Action("Reset") { session.resetView() }
                    }.padding(4).background(Ink.panel.opacity(0.95)).cornerRadius(9)
                }
            }.padding(13)
            }
            #endif
        }.frame(width: dimensions.width, height: dimensions.height).clipped()
    }

    private func navigate(_ event: DragGesture.Value, _ size: Point2, _ finished: Bool) {
        session.navigate(
            start: [Float(event.startLocation.x), Float(event.startLocation.y)],
            delta: [Float(event.translation.width), Float(event.translation.height)], viewport: size,
            finished: finished)
    }

}

private struct HandleControl: View {
    let session: Session
    let handle: Handle
    var body: some View {
        let a = handle.start
        let b = handle.end
        let color = Ink.axis(handle.axis)
        let angle = atan2(b.y - a.y, b.x - a.x)
        return ZStack {
            Rectangle().fill(color).frame(width: 78, height: 3)
                .rotationEffect(.radians(Double(angle)))
                .position(x: CGFloat((a.x + b.x) / 2), y: CGFloat((a.y + b.y) / 2))
            Text(["X", "Y", "Z"][handle.axis]).font(.system(size: 12, weight: .bold))
                .foregroundColor(.black).frame(width: 25, height: 25)
                .background(color).cornerRadius(session.tool == .scale ? 4 : 13)
                .position(x: CGFloat(b.x), y: CGFloat(b.y))
        }
    }
}

struct Timeline: View {
    let session: Session
    let keyControls: Bool
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                Action("Start") { session.seek(0) }
                Action(
                    session.playing ? "Pause" : session.elapsed >= session.duration ? "Replay" : "Play",
                    prominent: true
                ) { session.toggle() }
                Text(number(session.elapsed) + " s").font(.system(size: 12, weight: .medium, design: .monospaced))
                Spacer()
                if keyControls {
                    Text(session.sceneKeySummary).font(.system(size: 11)).foregroundColor(Ink.muted)
                }
                if session.hasCameraTrack {
                    Action("Follow camera", active: session.followingCamera) { session.toggleCamera() }
                } else {
                    Text(session.editor.document.animation?.name ?? session.physicsLabel).font(
                        .system(size: 12, weight: .semibold))
                }
                Text(number(session.duration) + " s").font(.system(size: 12)).foregroundColor(Ink.muted)
            }
            if keyControls { KeyMarkers(session: session) }
            Slider(
                value: Binding(get: { Double(session.elapsed) }, set: { session.slideTo(Float($0)) }),
                in: 0...Double(session.duration)
            )
            .tint(Ink.accent)
            if keyControls { KeyControls(session: session) }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.panel)
    }
}

struct CodePanel: View {
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Action("Radius.swift", active: !session.editingFinish) { session.editingFinish = false }
                Action("Finish.swift", active: session.editingFinish) { session.editingFinish = true }
                if let diagnostic = session.editingFinish ? session.finishDiagnostic : session.live.diagnostic {
                    Text(diagnostic).foregroundColor(Ink.amber).lineLimit(2).font(.system(size: 11))
                }
                Spacer()
                if session.hasCompiler {
                    if session.editingFinish && session.finishSource == Session.defaultFinish {
                        Action("Inputs") { session.installInputs() }
                    }
                    Action("Build", prominent: true) { session.applySource() }
                } else {
                    Text("Source preview").font(.system(size: 11)).foregroundColor(Ink.muted)
                }
            }
            if session.hasCompiler {
                TextEditor(
                    text: Binding(
                        get: { session.code },
                        set: { session.code = $0 })
                )
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(Ink.text)
            } else {
                ScrollView {
                    Text(session.code).font(.system(size: 13, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: .infinity)
            }
        }.padding(12).background(Ink.panel)
    }
}
