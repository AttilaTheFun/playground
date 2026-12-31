#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import SwiftUI

// GestureState resets on cancellation as well as on lift. Keep the visual
// offset and the release of its control together even on a very short tap.
private struct Contact {
    var offset = CGSize.zero
    let end: () -> Void
}

struct Cockpit: View {
    let world: Expedition
    let lens: OrbitLens
    let w: CGFloat
    let h: CGFloat
    @GestureState(reset: { touch, _ in touch?.end() }) private var look: Contact? = nil

    private var hintColor: Color {
        if lens.releaseReady { return Paint.sea }
        if lens.bubbleTint == 0 { return Paint.cream }
        let amount = Double(lens.bubbleTint) / 5
        return Color(red: 1 - 0.55 * amount, green: 0.977, blue: 0.877 + 0.123 * amount)
    }

    var body: some View {
        let narrow = w < 670
        // An inline preview can be nearly square or just a short strip
        // beside the code. Keep the route cue clear of the pilot's head.
        let short = h < 360
        let strip = h < 284 && !lens.editor.visible && !lens.hint.isEmpty
        let u: CGFloat = min(1, w / 369, short ? max(0.67, h / 410) : h / 424)
        let margin = min(w * 0.05, 40)
        let upper: CGFloat = short ? 8 : h > w ? max(50, h * 0.067) : h < 460 ? 10 : 22
        let side = w / 2 - margin
        let base = h / 2 - (short ? 12 : h > w ? 39 : 22)
        let layout = FocusLayout(width: Double(w), height: Double(h), panel: lens.editor.visible)
        let focused = lens.editor.focused && layout.size >= 96
        return ZStack {
            Color.clear.frame(width: w, height: h).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($look) { event, touch, _ in
                    let d = event.translation
                    let previous = touch?.offset ?? .zero
                    let change = SIMD2(Float(d.width - previous.width), Float(d.height - previous.height))
                    if focused { lens.editor.turnModel(change) }
                    else { lens.controls.look(by: change, dragging: true) }
                    touch = Contact(offset: d) { [controls = lens.controls] in controls.release(.look) }
                })
            if !strip && (!lens.editor.visible || !short) {
                HStack(spacing: w < 340 ? 4 : 8) {
                    if focused {
                        Text(String(describing: lens.editor.planet).uppercased()).tracking(1.15)
                            .font(.system(size: 13, weight: .heavy)).foregroundColor(Paint.gold)
                    } else {
                        Text(lens.status).tracking(w < 340 ? 0.4 : 1.15).font(.system(size: 13, weight: .heavy))
                            .foregroundColor(Paint.cream)
                        Text(lens.notes).font(.system(size: 14, weight: .heavy)).foregroundColor(Paint.gold)
                    }
                }.padding(.horizontal, w < 340 ? 9 : 16).frame(height: 44).background(Paint.night.opacity(0.77))
                    .cornerRadius(22).frame(width: 200, alignment: .leading)
                    .offset(x: 100 - side, y: upper + 22 - h / 2).allowsHitTesting(false)
            }
            Button(action: { lens.transition(.paused) }) {
                HStack(spacing: 5) {
                    Paint.cream.frame(width: 5, height: 16).cornerRadius(1.5)
                    Paint.cream.frame(width: 5, height: 16).cornerRadius(1.5)
                }.frame(width: 46, height: 46).background(Paint.night.opacity(0.75)).cornerRadius(23)
            }.buttonStyle(.plain).accessibilityLabel("Pause")
                .offset(x: side - 23, y: upper + 22 - h / 2)
            if !lens.watching && !lens.editor.visible && !lens.hasInspector {
                SmallButton("Edit") {
                    lens.controls.releaseAll()
                    lens.editor.show(world.state)
                }.offset(x: side - 85, y: upper + 22 - h / 2)
                #if os(WASI)
                if w >= 382 && !strip {
                    SmallButton(lens.swift.link == .watching ? "Linked" : "Swift", highlight: lens.swift.live) {
                        lens.controls.releaseAll()
                        lens.swift.open()
                    }.offset(x: side - 153, y: upper + 22 - h / 2)
                }
                #endif
            }
            if !focused && !lens.hint.isEmpty && (!lens.editor.visible || h > 480) {
                let trial = !lens.trialName.isEmpty
                let reserve: CGFloat = lens.watching || lens.hasInspector ? 54 : 118
                let limit = strip ? max(80, side * 2 - reserve) : narrow ? w - 24 : min(w * 0.48, 490)
                let bar = min(156, limit - 24)
                let center: CGFloat = narrow && !strip ? (trial ? 92 : 80) : (trial ? 34 : 22)
                VStack(spacing: 5) {
                    if trial && h > 440 {
                        Text(lens.trialName.uppercased()).tracking(1.3)
                            .font(.system(size: 11, weight: .heavy)).foregroundColor(Paint.gold)
                    }
                    Text(lens.hint).font(.system(size: strip ? 12 : narrow ? 14 : 15, weight: .semibold))
                        .foregroundColor(hintColor).multilineTextAlignment(.center)
                    if trial {
                        ZStack(alignment: .leading) {
                            Paint.cream.opacity(0.23).frame(width: bar, height: 5)
                            (lens.releaseReady ? Paint.sea : Paint.gold).frame(width: CGFloat(lens.charge) * bar / 40, height: 5)
                        }.frame(width: bar, height: 5).cornerRadius(3)
                    }
                }.padding(.horizontal, strip ? 8 : 16).padding(.vertical, strip ? 5 : 10)
                    .background(Paint.night.opacity(0.84)).cornerRadius(19)
                    .frame(maxWidth: limit)
                    .offset(x: strip ? -reserve / 2 : narrow ? 0 : 34, y: upper + center - h / 2)
                    .allowsHitTesting(false)
            }
            if lens.editor.visible {
                if !lens.editor.traveler && layout.size >= 96 {
                    SmallButton(focused ? "Follow" : "Focus", highlight: focused) {
                        lens.editor.end()
                        lens.editor.focused.toggle()
                    }.offset(x: side - 96, y: upper + 22 - h / 2)
                }
                let compact = layout.panelWidth < 254 || layout.panelY < 136
                let panelY = compact ? max(h / 2, CGFloat(layout.panelY)) : CGFloat(layout.panelY)
                PlanetInspector(editor: lens.editor, width: CGFloat(layout.panelWidth),
                                compactHeight: compact ? min(266, h - 16) : nil, code: {
                    #if os(WASI)
                    lens.editor.end()
                    lens.editor.visible = false
                    lens.swift.open()
                    #endif
                })
                    .offset(x: CGFloat(layout.panelX) - w / 2, y: panelY - h / 2)
            } else if lens.watching {
                FlightButton("Take over", main: true) {
                    lens.controls.releaseAll()
                    lens.controls.usedTouchControls()
                    lens.watching = false
                }.offset(y: base - 33)
            } else if lens.keyboardControls {
                let movement = w < 380 ? "WASD move · Space jump" : "WASD to move · Space to jump"
                let tools = "Drag to look · F to " + lens.field.lowercased()
                let keys = movement + (w < 570 ? "\n" : " · ") + tools
                Text(lens.focused ? keys : "Click to use the keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(lens.focused ? Paint.cream : Paint.gold)
                    .multilineTextAlignment(.center).frame(maxWidth: min(410, max(94, w - 160)))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Paint.night.opacity(0.78)).cornerRadius(20)
                    .offset(x: -50, y: h / 2 - 38).allowsHitTesting(false)
                FlightButton("Jump", main: true) {
                    lens.controls.setJump(true)
                    lens.controls.setJump(false)
                }.offset(x: w / 2 - 63, y: h / 2 - 38)
            } else {
                Stick(controls: lens.controls, r: u * 70, bearing: lens.stickBearing)
                    .offset(x: 73 * u - side, y: base - 74 * u)
                GravityPad(lens: lens, unit: u, recovery: world.state.objective == .recover || world.state.drifting)
                    .offset(x: side - 90 * u, y: base - 73 * u)
            }
        }.frame(width: w, height: h)
            .onChange(of: layout, initial: true) { _, value in
                lens.editor.layout = value
                if value.size < 96 { lens.editor.focused = false }
            }
    }
}

private struct Stick: View {
    let controls: OrbitControls
    let r: CGFloat
    let bearing: SIMD2<Float>?
    @GestureState(reset: { touch, _ in touch?.end() }) private var drag: Contact? = nil
    var body: some View {
        let travel = drag?.offset ?? .zero
        ZStack {
            Circle().fill(Paint.night.opacity(0.56)).frame(width: r * 2, height: r * 2)
            Circle().stroke(Color.white.opacity(0.44), lineWidth: 1.5).frame(width: r * 1.82, height: r * 1.82)
            Circle().fill(Paint.sea.opacity(0.18)).frame(width: r * 1.44, height: r * 1.44)
            Circle().fill(Paint.cream.opacity(0.92)).frame(width: 0.76 * r, height: 0.76 * r)
                .offset(x: travel.width, y: travel.height)
            if travel == .zero {
                Text("Move").font(.system(size: max(10, r * 0.18), weight: .bold)).foregroundColor(Paint.night)
                if let bearing {
                    // Match the gold diamonds suspended below the bell.
                    ZStack {
                        Paint.night.frame(width: r * 0.21, height: r * 0.21)
                        Paint.gold.frame(width: r * 0.15, height: r * 0.15)
                    }.rotationEffect(.degrees(45))
                        .offset(x: 0.91 * r * CGFloat(bearing.x), y: -0.91 * r * CGFloat(bearing.y))
                        .allowsHitTesting(false)
                }
            }
        }.frame(width: r * 2, height: r * 2).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($drag) { event, touch, _ in
                let x = event.location.x - r
                let y = event.location.y - r
                if touch == nil { controls.usedTouchControls() }
                let k = max(0.59 * r, (x * x + y * y).squareRoot())
                let offset = CGSize(width: x / k * r * 0.59, height: y / k * r * 0.59)
                touch = Contact(offset: offset) { [controls] in controls.release(.move) }
                controls.setMove([Float(x / k), -Float(y / k)])
            })
            .onDisappear { controls.release(.move) }.accessibilityLabel("Move")
    }
}

private struct GravityPad: View {
    let lens: OrbitLens
    let unit: CGFloat
    let recovery: Bool
    @GestureState(reset: { touch, _ in touch?.end() }) private var hold: Contact? = nil

    var body: some View {
        let active = hold != nil
        let u = unit
        let d = u * 92
        let s = u * 80
        let retry = recovery || !lens.trialName.isEmpty
        return ZStack {
            Button(action: {
                lens.controls.setJump(true)
                lens.controls.setJump(false)
            }) {
                Text("Jump").font(.system(size: max(12, 17 * u), weight: .heavy))
                    .foregroundColor(Paint.night)
                    .frame(width: d, height: d)
                    .background(Paint.gold).cornerRadius(d / 2)
            }.buttonStyle(.plain).offset(x: 42 * u, y: 17 * u)
            Text(lens.field).font(.system(size: max(10, 14 * u), weight: .bold))
                .foregroundColor(active ? Paint.night : Paint.sea)
                .frame(width: s, height: s).background(active ? Paint.sea : Paint.night.opacity(0.83))
                .cornerRadius(s / 2).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($hold) { _, touch, _ in
                    touch = Contact { [controls = lens.controls] in controls.release(.gravity) }
                    lens.controls.setAction(true)
                }).onDisappear { lens.controls.release(.gravity) }
                .offset(x: -42 * u, y: -27 * u)
            if retry || lens.mode != nil {
                Button(action: {
                    lens.controls.usedTouchControls()
                    if retry { lens.controls.reset(); return }
                    let all = GravityTool.allCases
                    guard let mode = lens.mode, let i = all.firstIndex(of: mode) else { return }
                    lens.controls.select(all[(i + 1) % all.count])
                }) {
                    Text(retry ? "Retry" : "Switch").font(.system(size: max(10, u * 13), weight: .bold)).foregroundColor(.white)
                        .frame(width: u * 72, height: max(36, u * 44)).background(Paint.night.opacity(0.73)).cornerRadius(22)
                }.buttonStyle(.plain).offset(x: -45 * u, y: 43 * u)
            }
        }.frame(width: 180 * u, height: 146 * u)
    }
}
#endif
