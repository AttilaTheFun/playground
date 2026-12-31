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
    @State private var more = false
    private var film: Theater { lens.film }
    private var compact: Bool {
        #if os(iOS) || os(macOS)
        // Leave space to scroll the export choices under a size warning.
        if film.exporting && h < 420 { return true }
        #endif
        return w < 300 || h < 284
    }
    private var singleRow: Bool { h < 224 }
    private var panelWidth: CGFloat { min(w - (compact ? 8 : 18), 646) }
    private var inset: CGFloat { compact ? 6 : 12 }
    private var cameraInset: CGFloat { panelWidth < 320 ? 6 : inset }

    var body: some View {
        ZStack {
            Color.clear.frame(width: w, height: h).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    let d = event.translation
                    let dx = Float(d.width - previous.width)
                    let dy = Float(d.height - previous.height)
                    previous = d
                    guard !film.exporting else { return }
                    if dx != 0 || dy != 0 { lens.controls.usedTouchControls(); film.manual() }
                    if film.pan { film.rig.fly([-dx, dy], around: world.state) }
                    else { film.rig.rotate(dx, dy) }
                }.onEnded { _ in previous = .zero })
            if compact && film.exporting {
                VStack(spacing: 4) {
                    dismiss
                    if film.delivery == .recording {
                        Spacer(minLength: 0)
                        delivery
                    } else {
                        ScrollView {
                            VStack(spacing: 4) {
                                message
                                delivery
                            }.frame(width: panelWidth)
                        }
                    }
                }.frame(width: panelWidth, height: min(270, h - 8))
            } else {
                VStack(spacing: compact ? 4 : 9) {
                    HStack(spacing: 6) {
                        SmallButton("Back", inset: inset) { lens.closeTheater(world, resumeHere: false) }
                        Spacer(minLength: 0)
                        if compact {
                            SmallButton(more ? "Done" : "More", inset: inset) { more.toggle() }
                        } else {
                            Text("THEATER").tracking(1.7).font(.system(size: 13, weight: .heavy))
                                .foregroundColor(Paint.cream).padding(.horizontal, 13).frame(height: 36)
                                .background(Paint.night.opacity(0.7)).cornerRadius(19)
                        }
                        Spacer(minLength: 0)
                        SmallButton("Play here", highlight: true, inset: inset) {
                            lens.controls.usedTouchControls()
                            lens.closeTheater(world, resumeHere: true)
                        }
                    }
                    if !compact && !film.exporting { swap }
                    Spacer(minLength: 0)
                    message
                    if film.exporting {
                        delivery
                    } else if compact && more {
                        HStack(spacing: 4) {
                            if singleRow { lastJump }
                            speed
                            swap
                            if panelWidth < 270 && (!singleRow || !film.hasOriginal) { director }
                        }
                        camera
                    } else {
                        if !compact { camera }
                        timeline
                    }
                }.frame(width: panelWidth, height: compact ? h - 8 : max(200, h - (h > w ? 94 : 32)))
            }
        }.frame(width: w, height: h)
    }

    @ViewBuilder private var swap: some View {
        if film.hasOriginal {
            SmallButton("Swap takes", inset: inset) {
                do { try film.showOriginal(world) } catch { film.message = "Couldn't switch to this take" }
            }
        }
    }

    @ViewBuilder private var message: some View {
        if !film.message.isEmpty {
            Text(film.message).font(.system(size: 13, weight: .bold)).foregroundColor(Paint.cream)
                .padding(9).background(Paint.night.opacity(0.86)).cornerRadius(16)
        }
    }

    private var director: some View {
        SmallButton("Director", highlight: film.directed, inset: cameraInset) {
            film.setDirector(!film.directed)
        }
    }

    private var camera: some View {
        HStack(spacing: 6) {
            SmallButton(film.pan ? "Fly" : "Orbit", highlight: film.pan, inset: cameraInset) { film.pan.toggle() }
            SmallButton("−") { film.manual(); film.rig.zoom(1.32) }
            SmallButton("+") { film.manual(); film.rig.zoom(1 / 1.32) }
            SmallButton("Follow", inset: cameraInset) { film.setDirector(false) }
            if panelWidth >= 270 { director }
        }
    }

    private var dismiss: some View {
        SmallButton(film.delivery == .ready || film.delivery == .none || film.delivery == .testReady ? "Close" : "Cancel") {
            lens.dismissExport()
        }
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
                #elseif os(iOS) || os(macOS)
                SmallButton("Create replay link", inset: inset) { film.prepareReplayLink(world) }
                #endif
                SmallButton("Test first missed landing", inset: inset) { film.findMiss(world) }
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
                    SmallButton("Finish movie", highlight: true) { film.finishMovie(at: world.tick) }
                    #endif
                case .ready:
                    #if os(WASI)
                    SmallButton("Save movie", highlight: true) { film.saveMovie() }
                    #elseif os(macOS) || os(iOS)
                    if let item = film.item {
                        if item.isFileURL {
                            ShareLink(item: item)
                        } else {
                            ShareLink(item: item, preview: SharePreview("Orbit replay", image: Image(systemName: "play.circle"))) {
                                Label("Share replay link", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .bold)).foregroundColor(Paint.gold).frame(height: 42)
                            }.buttonStyle(.plain)
                        }
                    }
                    #endif
                case .saving:
                    Text("…").foregroundColor(Paint.gold)
                }
                if !compact { dismiss }
            }
        }.padding(compact ? 6 : 13).background(Paint.night.opacity(0.9)).cornerRadius(24)
    }

    private var lastJump: some View {
        SmallButton("Last jump", inset: inset) {
            lens.sound.stop()
            film.lastJump(world)
        }
    }

    private var speed: some View {
        SmallButton(film.speed == 1 ? "1×" : film.speed == 0.25 ? "¼×" : "2×", inset: inset) {
            lens.sound.stop()
            film.speed = film.speed == 1 ? 0.25 : film.speed == 0.25 ? 2 : 1
        }
    }

    private var slider: some View {
        Slider(value: Binding(get: { Double(film.playhead) }, set: {
            lens.sound.stop()
            film.scrub(world, to: Int($0.rounded()))
        }), in: 0...Double(max(1, film.duration)))
    }

    private var timeline: some View {
        VStack(spacing: 5) {
            if w >= 460 && h >= 370, let hint = lens.theaterControl.theaterHint {
                Text(hint).font(.system(size: 12, weight: .semibold)).foregroundColor(Paint.cream)
                    .lineLimit(1)
            }
            if !singleRow {
                HStack(spacing: 9) {
                    Text(timestamp(film.playhead)).font(.system(size: 13, weight: .heavy)).foregroundColor(Paint.sea)
                    slider
                    Text(timestamp(film.duration)).font(.system(size: 13, weight: .bold)).foregroundColor(Paint.cream)
                }.frame(width: panelWidth - (compact ? 10 : 36), height: 34)
            }
            HStack(spacing: 5) {
                if !singleRow { lastJump }
                SmallButton(film.playing ? "Pause" : "Play", highlight: true, inset: inset) { film.toggle(world) }
                if !compact { speed }
                if singleRow {
                    // Reserve the width of Pause and Export, including
                    // their insets, when all three share this row.
                    slider.frame(width: max(50, panelWidth - 148))
                }
                SmallButton("Export", inset: inset) {
                    lens.controls.releaseAll()
                    film.freeze(world)
                    film.message = ""
                    lens.sound.stop()
                    film.exporting = true
                }
            }
        }.padding(compact ? 4 : 9).frame(width: panelWidth).background(Paint.night.opacity(0.92)).cornerRadius(24)
    }

    private func timestamp(_ tick: Int) -> String {
        let deci = tick * 10 / Flight.tickRate
        return String(deci / 10) + "." + String(deci % 10) + "s"
    }
}
#endif
