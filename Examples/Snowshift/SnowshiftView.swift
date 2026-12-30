import Isomer
import SwiftUI

let ink = Color(red: 0.055, green: 0.078, blue: 0.18)
let lime = Color(red: 0.83, green: 1, blue: 0.27)
let ice = Color(red: 0.59, green: 0.89, blue: 1)
let coral = Color(red: 1, green: 0.37, blue: 0.33)

private struct Chip: View {
    var title: String
    var bright: Bool
    var go: () -> Void
    init(_ title: String, _ bright: Bool = false, _ go: @escaping () -> Void) {
        self.title = title
        self.bright = bright
        self.go = go
    }
    var body: some View {
        Button(action: go) {
            Text(title).font(.system(size: 13, weight: .bold))
                .foregroundColor(bright ? ink : .white).lineLimit(1)
                .padding(.horizontal, 14).frame(height: 44)
                .background(bright ? lime : ink).cornerRadius(12)
        }.buttonStyle(.plain)
    }
}

struct SnowshiftView: View {
    let close: () -> Void
    @State private var game = SnowRun()
    @State private var browsing = false
    #if !os(WASI)
    @Environment(\.scenePhase) private var phase
    #endif

    var body: some View {
        Group {
            if game.deviceLost {
                VStack(spacing: 16) {
                    Text("Snowshift lost its graphics connection.").multilineTextAlignment(.center)
                    Chip("Reload", true) { game.reloadGraphics() }
                    Chip("Done", false, close)
                }
            } else if browsing {
                VStack(spacing: 4) {
                    HStack {
                        Button("Back to Snowshift") { browsing = false }
                        Spacer()
                    }.padding(10)
                    SwiftFiles(
                        files: ExampleSources.files.keys.filter { $0.hasPrefix("Examples/Snowshift/") }.sorted(),
                        preferred: "Examples/Snowshift/Ride.swift"
                    ) { path in
                        SwiftListing(source: ExampleSources.files[path] ?? "")
                    }
                }
            } else {
                GeometryReader { geo in
                    SnowScreen(game: game, w: geo.size.width, h: geo.size.height, close: close) {
                        game.pause()
                        browsing = true
                    }
                }
                #if os(WASI)
                .onAppear { _ = profiles?.snowActive(value: true) }
                .onDisappear { _ = profiles?.snowActive(value: false) }
                #endif
            }
        }
        #if !os(WASI)
        .onChange(of: phase) { if phase != .active { game.pause() } }
        #endif
        .onDisappear { game.pause() }
    }
}

private struct SnowScreen: View {
    let game: SnowRun
    let w: CGFloat
    let h: CGFloat
    let close: () -> Void
    let browse: () -> Void
    #if os(macOS)
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        let mobile = w < 720 || h < 500
        let layout = PadLayout(width: w, height: h)
        ZStack {
            MetalView { target in
                do { try game.draw(target) } catch {
                    game.pause()
                    game.fault = String(describing: error)
                }
            }.frame(width: w, height: h)
            if game.hud.phase == .riding {
                Controller(layout: layout, pad: game.pad)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        surface(layout, left: true)
                        surface(layout, left: false)
                    }
                }
            }
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    if game.hud.phase == .riding {
                        score(mobile)
                        Spacer()
                        Chip("Pause") { game.toggle() }
                    } else {
                        Chip("Done", false, close)
                        Spacer()
                        Chip(game.muted ? "Unmute" : "Mute") { game.muted.toggle() }
                        Chip("Swift", false, browse)
                    }
                }
                if !game.fault.isEmpty {
                    Text(game.fault).padding().background(ink).foregroundColor(.white)
                    Spacer()
                } else if game.hud.phase == .riding {
                    if !game.hud.banner.isEmpty {
                        Text(game.hud.banner).font(.system(size: 20, weight: .heavy))
                            .foregroundColor(.white).padding(10).background(ink).cornerRadius(10)
                    }
                    Spacer()
                } else {
                    if h > 490 { Spacer() }
                    HStack {
                        if h < 360 {
                            ScrollView { menu(true) }
                        } else {
                            menu(mobile || h < 545)
                        }
                        Spacer(minLength: 0)
                    }
                    if !mobile { Spacer() }
                    if w > 860 && h > 515 {
                        HStack {
                            hint("A D  /  Carve")
                            hint("W S  /  Boost or brake")
                            hint("Space  /  Jump")
                            hint("J K L  /  Tricks")
                            hint("P  /  Pause")
                            hint("R  /  Restart")
                        }
                    }
                }
            }.padding(mobile ? 12 : 24).frame(width: w, height: h)
        }
        .accessibilityIdentifier("snowshift-game")
        #if os(macOS)
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true }
        .onChange(of: game.hud.phase) { focused = true }
        .onKeyPress(phases: [.down, .up, .repeat]) { press in
            guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            let key = press.characters.uppercased()
            guard ["A", "D", "W", "S", "J", "K", "L", "P", "R", " "].contains(key) else { return .ignored }
            if press.phase != .repeat {
                game.key(key == " " ? "Space" : "Key" + key, down: press.phase == .down)
            }
            return .handled
        }
        #endif
    }

    // Each thumb owns a separate gesture. Both use coordinates in the Metal viewport.
    private func surface(_ layout: PadLayout, left: Bool) -> some View {
        let height = min(h, 216 * layout.unit + (h > 500 ? 24 : 12))
        return Color.clear.frame(width: left ? layout.divider : w - layout.divider, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let point = CGPoint(x: event.location.x + (left ? 0 : layout.divider), y: event.location.y + h - height)
                game.touch(point, steering: left, layout: layout)
            }.onEnded { _ in
                game.touch(nil, steering: left, layout: layout)
            })
            .onDisappear { game.touch(nil, steering: left, layout: layout) }
    }

    func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .bold)).foregroundColor(ink)
            .padding(9).background(Color.white.opacity(0.86)).cornerRadius(9)
    }
    func menu(_ small: Bool) -> some View {
        let phase = game.hud.phase
        let finished = phase == .finished
        return VStack(alignment: .leading, spacing: small ? 9 : 15) {
            Text("ASTRA   /   AFTERGLOW   /   1.62 KM").font(.system(size: 12, weight: .heavy))
                .foregroundColor(lime)
            Text(finished ? game.hud.medal : phase == .paused ? "PAUSED" : "SNOWSHIFT")
                .font(.system(size: small ? 37 : 57, weight: .black)).foregroundColor(.white)
            if finished {
                Text(String(game.hud.points) + " PTS    ·    " + String(game.hud.gems) + " GEMS").font(
                    .system(size: 21, weight: .heavy)
                ).foregroundColor(lime)
                Text(
                    "Best " + String(game.hud.best) + "    /    " + clock(game.hud.tenths) + " s    /    "
                        + String(game.hud.falls) + " falls"
                )
                .foregroundColor(.white)
            } else {
                Text(
                    "Carve left or right. Push up to boost, down to brake. Slide from Jump to Spin, Grab or Backflip. Gold at 15,000 pts."
                )
                .font(.system(size: small ? 14 : 16, weight: .medium)).foregroundColor(.white)
            }
            HStack {
                Chip(phase == .paused ? "Resume" : finished ? "Ride again" : "Drop in   ↗", true) { game.toggle() }
                if phase == .paused { Chip("Restart") { game.reset() } }
            }
        }.padding(small ? 16 : 26).frame(maxWidth: small ? 330 : 465, alignment: .leading).background(ink)
            .cornerRadius(22)
    }
    func clock(_ ticks: Int) -> String { String(ticks / 10) + "." + String(ticks % 10) }
    func score(_ small: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Text(String(game.hud.points)).foregroundColor(.white).font(
                    .system(size: small ? 23 : 32, weight: .black))
                Text("PTS").foregroundColor(ice).font(.system(size: 12, weight: .bold))
                if game.hud.pending > 0 { Text("+" + String(game.hud.pending)).foregroundColor(lime).bold() }
            }
            Text(String(game.hud.speed) + " km/h   ·   " + String(1620 - game.hud.distance) + " m left").font(
                .system(size: 12, weight: .bold)
            ).foregroundColor(.white)
            HStack(spacing: 0) {
                Rectangle().fill(lime).frame(width: CGFloat(game.hud.boost) * 1.35, height: 5)
                Spacer(minLength: 0)
            }.frame(width: 135, height: 5).background(Color.white.opacity(0.2)).cornerRadius(2)
        }.padding(12).background(ink).cornerRadius(14)
    }
}
