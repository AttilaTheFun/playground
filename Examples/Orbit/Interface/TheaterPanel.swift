#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import SwiftUI
import ShakerWorld

struct SmallButton: View {
    let name: String
    let highlight: Bool
    let inset: CGFloat
    let go: () -> Void
    init(_ name: String, highlight: Bool = false, inset: CGFloat = 12, _ go: @escaping () -> Void) {
        self.name = name
        self.highlight = highlight
        self.inset = inset
        self.go = go
    }
    var body: some View {
        Button(action: go) {
            Text(name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                .foregroundColor(highlight ? Paint.night : Paint.cream)
                .padding(.horizontal, inset).frame(height: 42)
                .background(highlight ? Paint.gold : Paint.night.opacity(0.9)).cornerRadius(20)
        }.buttonStyle(.plain)
    }
}

struct TheaterPanel: View {
    let world: Expedition
    let lens: OrbitLens
    let w: CGFloat
    let h: CGFloat
    @State private var previous = CGSize.zero
    private var film: Theater { lens.film }
    private var panelWidth: CGFloat { min(w - 18, 646) }

    var body: some View {
        ZStack {
            Color.clear.frame(width: w, height: h).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    let d = event.translation
                    let dx = Float(d.width - previous.width)
                    let dy = Float(d.height - previous.height)
                    if dx != 0 || dy != 0 { lens.controls.usedTouchControls(); film.manual() }
                    if film.pan { film.rig.fly([-dx, dy], around: world.state) }
                    else { film.rig.rotate(dx, dy) }
                    previous = d
                }.onEnded { _ in previous = .zero })
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    SmallButton("Back") { lens.closeTheater(world, resumeHere: false) }
                    Spacer(minLength: 0)
                    Text("THEATER").tracking(1.7).font(.system(size: 13, weight: .heavy))
                        .foregroundColor(Paint.cream).padding(.horizontal, 13).frame(height: 36)
                        .background(Paint.night.opacity(0.7)).cornerRadius(19)
                    Spacer(minLength: 0)
                    SmallButton("Play here", highlight: true) {
                        lens.controls.usedTouchControls()
                        lens.closeTheater(world, resumeHere: true)
                    }
                }
                if film.hasOriginal && !film.exporting {
                    SmallButton("Swap takes") {
                        do { try film.showOriginal(world) } catch { film.message = "Couldn't switch to this take" }
                    }
                }
                Spacer(minLength: 0)
                if !film.message.isEmpty {
                    Text(film.message).font(.system(size: 13, weight: .bold)).foregroundColor(Paint.cream)
                        .padding(9).background(Paint.night.opacity(0.86)).cornerRadius(16)
                }
                if film.exporting {
                    delivery
                } else {
                    HStack(spacing: 6) {
                        SmallButton(film.pan ? "Fly" : "Orbit", highlight: film.pan) { film.pan.toggle() }
                        SmallButton("−") { film.manual(); film.rig.zoom(1.32) }
                        SmallButton("+") { film.manual(); film.rig.zoom(1 / 1.32) }
                        SmallButton("Follow") { film.setDirector(false) }
                        if w > h && w >= 440 {
                            SmallButton("Director", highlight: film.directed) {
                                film.setDirector(!film.directed)
                            }
                        }
                    }
                    timeline
                }
            }.frame(width: panelWidth, height: max(200, h - (h > w ? 94 : 32)))
        }.frame(width: w, height: h)
    }

    private var delivery: some View {
        VStack(spacing: 9) {
            if film.delivery == .none {
                Text(film.rangeLabel).font(.system(size: 14, weight: .semibold)).foregroundColor(Paint.sea)
                #if os(WASI)
                if lens.replay.manualURL.isEmpty {
                    SmallButton("Copy replay link") { lens.replay.copy(world, film: film) }
                } else {
                    TextEditor(text: .constant(lens.replay.manualURL))
                        .frame(width: min(410, w - 64), height: 54)
                }
                #endif
                SmallButton("Test first missed landing") { film.findMiss(world) }
            }
            HStack(spacing: 6) {
                switch film.delivery {
                case .none:
                    SmallButton("Movie", highlight: true) { film.beginExport(world, sound: !lens.muted) }
                    SmallButton("Replay file") { film.saveTake(world) }
                case .checking:
                    ProgressView()
                case .testReady:
                    SmallButton("Save test", highlight: true) { film.saveTest() }
                case .recording:
                    #if os(WASI)
                    SmallButton("Finish movie", highlight: true) { film.finishMovie() }
                    #endif
                case .ready:
                    #if os(WASI)
                    SmallButton("Save movie", highlight: true) { film.saveMovie() }
                    #elseif os(macOS) || os(iOS)
                    if let item = film.item { ShareLink(item: item) }
                    #endif
                case .saving:
                    Text("…").foregroundColor(Paint.gold)
                }
                SmallButton(film.delivery == .ready || film.delivery == .none || film.delivery == .testReady ? "Close" : "Cancel") {
                    lens.dismissExport()
                }
            }
        }.padding(13).background(Paint.night.opacity(0.9)).cornerRadius(24)
    }

    private var timeline: some View {
        VStack(spacing: 5) {
            if w >= 460 && h >= 370, let hint = lens.theaterControl.theaterHint {
                Text(hint).font(.system(size: 12, weight: .semibold)).foregroundColor(Paint.cream)
                    .lineLimit(1)
            }
            HStack(spacing: 9) {
                Text(timestamp(film.playhead)).font(.system(size: 13, weight: .heavy)).foregroundColor(Paint.sea)
                Slider(value: Binding(get: { Double(film.playhead) }, set: {
                    lens.sound.stop()
                    film.scrub(world, to: Int($0.rounded()))
                }), in: 0...Double(max(1, film.duration)))
                Text(timestamp(film.duration)).font(.system(size: 13, weight: .bold)).foregroundColor(Paint.cream)
            }.frame(width: panelWidth - 36, height: 34)
            HStack(spacing: 5) {
                SmallButton("Last jump") {
                    lens.sound.stop()
                    film.lastJump(world)
                }
                SmallButton(film.playing ? "Pause" : "Play", highlight: true) { film.toggle(world) }
                SmallButton(film.speed == 1 ? "1×" : film.speed == 0.25 ? "¼×" : "2×") {
                    lens.sound.stop()
                    film.speed = film.speed == 1 ? 0.25 : film.speed == 0.25 ? 2 : 1
                }
                SmallButton("Export") {
                    lens.controls.releaseAll()
                    film.freeze(world)
                    film.message = ""
                    lens.sound.stop()
                    film.exporting = true
                }
            }
        }.padding(9).frame(width: panelWidth).background(Paint.night.opacity(0.92)).cornerRadius(24)
    }

    private func timestamp(_ tick: Int) -> String {
        let deci = tick * 10 / Flight.tickRate
        return String(deci / 10) + "." + String(deci % 10) + "s"
    }
}
#endif
