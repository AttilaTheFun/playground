#if canImport(SwiftUI) && canImport(Metal)
import SwiftUI
import ShakerWorld

enum Paint {
    static let night = Color(red: 0.059, green: 0.087, blue: 0.187)
    static let gold = Color(red: 1.0, green: 0.808, blue: 0.34)
    static let cream = Color(red: 1.0, green: 0.977, blue: 0.877)
    static let sea = Color(red: 0.433, green: 0.977, blue: 0.886)
}

private extension View {
    func padItem(_ item: FlightMenu.Item, _ lens: OrbitLens) -> some View {
        overlay {
            if lens.padFocus == item {
                RoundedRectangle(cornerRadius: 25).stroke(Paint.sea, lineWidth: 3)
                    .padding(-2).allowsHitTesting(false)
            }
        }.id(item.rawValue)
    }
}

struct FlightDeck: View {
    let world: Expedition
    let lens: OrbitLens
    let w: CGFloat
    let h: CGFloat
    var vertical: Bool { h > w * 1.04 }
    private var touchHints: Bool {
        #if os(iOS)
        true
        #else
        vertical
        #endif
    }
    var compact: Bool { w < 690 || h < 490 }
    private var narrow: Bool { w < 320 }
    private var saveIssue: FlightLog.SaveIssue? { lens.replay.visiting ? nil : lens.saveIssue }

    private var menu: FlightMenu? {
        switch lens.stage {
        case .title:
            guard !lens.replay.presenting else { return nil }
            return .title(saved: !lens.resumeName.isEmpty, unlocked: lens.unlocked,
                          compact: w <= 348, list: lens.showingFlights)
        case .paused, .complete:
            return .pause(complete: lens.stage == .complete, listen: !lens.watching && world.state.canListen,
                          issue: saveIssue, theater: world.recording.duration > 0)
        default: return nil
        }
    }

    private func small(_ item: FlightMenu.Item, _ label: String, highlight: Bool = false,
                       inset: CGFloat = 12) -> some View {
        SmallButton(label, highlight: highlight, inset: inset) { lens.choose(item, in: world) }
            .padItem(item, lens)
    }

    // Alongside the editor a phone can leave less than one card of height.
    @ViewBuilder private func card<Content: View>(_ content: Content) -> some View {
        if narrow || h < 340 || (saveIssue != nil && lens.stage != .title && h < 520) {
            ScrollViewReader { reader in
                ScrollView {
                    content.multilineTextAlignment(.center)
                        .frame(width: w).fixedSize(horizontal: false, vertical: true).frame(minHeight: h)
                }.frame(width: w, height: h)
                    .onChange(of: lens.padFocus, initial: true) { _, item in
                        if let item { reader.scrollTo(item.rawValue) }
                    }
            }
        } else { content }
    }

    @ViewBuilder private func actions<Content: View>(
        spacing: CGFloat, @ViewBuilder _ content: () -> Content
    ) -> some View {
        let buttons = content()
        if narrow { VStack(spacing: 6) { buttons } }
        else { HStack(spacing: spacing) { buttons } }
    }

    var body: some View {
        ZStack {
            switch lens.stage {
            case .title:
                if lens.replay.presenting {
                    Color.black.opacity(0.55).frame(width: w, height: h)
                    card(replay)
                } else if lens.showingFlights {
                    Color.black.opacity(0.47).frame(width: w, height: h)
                    card(flightList)
                } else { front }
            case .exploring:
                Cockpit(world: world, lens: lens, w: w, h: h)
                if let saveIssue, !lens.editor.visible,
                    (!lens.keyboardControls || saveIssue == .conflict),
                    (h >= 540 || (w >= 680 && h >= 350)) {
                    Text(saveIssue == .conflict ? "Continue changed · Pause for options" : "Save failed · Pause for details")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Paint.gold).padding(8).background(Paint.night.opacity(0.92))
                        .cornerRadius(16).offset(y: h / 2 - (lens.keyboardControls ? 104 : w >= 680 ? 64 : 210))
                        .allowsHitTesting(false)
                }
            case .theater:
                TheaterPanel(world: world, lens: lens, w: w, h: h)
            case .paused, .complete:
                Color.black.opacity(0.56).frame(width: w, height: h)
                card(pause)
            }
            #if os(WASI)
            if lens.swift.visible {
                SwiftPanel(session: lens.swift, world: world, w: w, h: h)
            }
            #endif
        }.frame(width: w, height: h)
            .onChange(of: menu, initial: true) { _, value in lens.showMenu(value) }
    }

    private var front: some View {
        let font = vertical ? min(w * 0.228, h * 0.12, 132) : min(0.125 * w, 0.173 * h, 178)
        let x = vertical ? 0 : max(0.243 * w, 14 + 1.8 * font) - w / 2
        let titleY = vertical ? max(78, 0.139 * h) : 0.199 * h
        let bottom = vertical ? max(66, h * 0.105) : max(60, h * 0.145)
        // A resizable player beside the editor can be landscape but too
        // narrow to center both actions under the left-aligned wordmark.
        let leading = !vertical && w < 735
        return ZStack {
            FlightTitle(size: font).offset(x: x, y: titleY - h / 2)
            HStack(spacing: narrow ? 6 : 10) {
                let name = lens.resumeName.isEmpty ? "Begin flight" : "Continue"
                let primary: FlightMenu.Item = lens.resumeName.isEmpty ? .begin : .resumeSave
                if narrow {
                    small(primary, name, highlight: true, inset: 9)
                } else {
                    FlightButton(name, main: true, compact: w < 370) { lens.confirm(world) }
                        .padItem(primary, lens)
                }
                if menu?.items.contains(.flights) == true {
                    small(.flights, "Flights")
                } else {
                    Button(action: { lens.choose(.watch, in: world) }) {
                        Text("Watch flight").font(.system(size: 14, weight: .bold)).foregroundColor(Paint.cream)
                            .padding(.horizontal, 16).frame(height: 50)
                            .background(Paint.night.opacity(0.86)).cornerRadius(25)
                    }.buttonStyle(.plain).padItem(.watch, lens)
                }
            }.frame(width: max(1, w - 32), alignment: leading ? .leading : .center)
                .offset(x: leading ? 0 : x, y: h / 2 - bottom - 20)
            SmallButton("Open replay") { lens.replay.choose() }
                .frame(width: max(1, w - 32), alignment: leading ? .leading : .center)
                .offset(x: leading ? 0 : x, y: h / 2 - bottom + 33)
        }
    }

    private func stamp(_ tick: Int) -> String {
        let seconds = tick / Flight.tickRate
        let remainder = String(seconds % 60)
        let tenths = (tick % Flight.tickRate) * 10 / Flight.tickRate
        return "\(seconds / 60):" + (remainder.count == 1 ? "0" : "") + remainder + ".\(tenths)"
    }

    private var replay: some View {
        VStack(spacing: 12) {
            if let offer = lens.replay.offer {
                Text("Shared flight").font(.system(size: 24, weight: .heavy)).foregroundColor(Paint.cream)
                Text("Theater  ·  \(stamp(offer.start)) / \(stamp(offer.recording.duration))")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(Paint.sea)
                Text("Your progress stays separate. Export a replay to keep your own take.")
                    .font(.system(size: 14)).foregroundColor(.white).multilineTextAlignment(.center)
                actions(spacing: 8) {
                    SmallButton("Watch replay", highlight: true) { lens.openReplay(world, .watch) }
                    SmallButton("Play here") { lens.openReplay(world, .play) }
                }
                if offer.start > 0 {
                    SmallButton("Watch from start") { lens.openReplay(world, .beginning) }
                }
            } else {
                Text("Can’t open replay").font(.system(size: 22, weight: .bold)).foregroundColor(Paint.cream)
                Text(lens.replay.problem).font(.system(size: 14)).foregroundColor(.white)
                    .multilineTextAlignment(.center)
            }
            actions(spacing: 10) {
                SmallButton("Cancel") { lens.replay.dismiss() }
                if lens.replay.offer == nil {
                    SmallButton("Choose file", highlight: true) { lens.replay.choose() }
                }
            }
        }.frame(width: min(310, max(1, w - (narrow ? 26 : 66)))).padding(narrow ? 10 : 20)
            .background(Paint.night.opacity(0.96)).cornerRadius(26)
    }

    private var flightList: some View {
        VStack(spacing: compact ? 11 : 16) {
            Text("Flights").font(.system(size: 28, weight: .heavy)).foregroundColor(Paint.cream)
            if !lens.resumeName.isEmpty {
                small(.resumeSave, "Continue at " + lens.resumeName, highlight: true)
            }
            Text("The Lost Chord").font(.system(size: 16, weight: .bold)).foregroundColor(Paint.sea)
            actions(spacing: 9) {
                small(.begin, "Begin flight", highlight: true)
                small(.watch, "Watch flight")
            }
            if lens.unlocked {
                Text("Countermelody").font(.system(size: 16, weight: .bold)).foregroundColor(Paint.sea)
                actions(spacing: 9) {
                    small(.trials, "Start trials", highlight: true)
                    small(.watchTrials, "Watch trials")
                }
            }
            small(.back, "Back")
        }.padding(compact ? 14 : 24).background(Paint.night.opacity(0.96)).cornerRadius(26)
    }

    private var pause: some View {
        VStack(spacing: narrow ? 7 : compact ? 11 : 19) {
            Text(lens.stage == .complete ? (lens.expert ? "A second dawn" : "Dawn returns") :
                    (lens.replay.visiting ? "Replay paused" : "Flight paused"))
                .font(.system(size: narrow ? 21 : compact ? 26 : 38, weight: .black)).foregroundColor(Paint.cream)
            if menu?.items.contains(.listen) == true {
                small(.listen, world.state.trail == nil ? "Listen for an overtone" : "Stop the hint", highlight: true)
            } else if saveIssue == nil {
                Text(lens.stage == .complete ? "Six voices brought the sun back." : "Wake the bells. Bring their chord home.")
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(Paint.sea)
            }
            if saveIssue == .conflict {
                VStack(spacing: 6) {
                    Text("Another tab changed Continue.")
                        .font(.system(size: 15, weight: .bold)).foregroundColor(Paint.gold)
                    Text(lens.stage == .complete ? "Explore keeps this flight unsaved." : "Resume keeps this flight unsaved.")
                        .font(.system(size: 14)).foregroundColor(Paint.cream)
                    small(.openNewerSave, "Open newer save", highlight: true)
                }.multilineTextAlignment(.center).frame(maxWidth: min(300, w - 32))
            } else if let saveIssue {
                VStack(spacing: 6) {
                    Text(saveIssue == .storage ? "Couldn’t save progress." : "Flight too large to save.")
                        .font(.system(size: 15, weight: .bold)).foregroundColor(Paint.gold)
                    Text(lens.resumeName.isEmpty ? "No checkpoint saved." : "Continue still starts at \(lens.resumeName).")
                        .font(.system(size: 14)).foregroundColor(Paint.cream)
                    if saveIssue == .storage {
                        small(.retrySave, "Retry save", highlight: true)
                    }
                }.multilineTextAlignment(.center).frame(maxWidth: min(300, w - 32))
            }
            if lens.stage == .complete {
                let progress = world.state.overtoneProgress(including: lens.savedOvertones)
                Text(String(progress.count) + " of 5 overtones found")
                    .font(.system(size: 15, weight: .bold)).foregroundColor(Paint.gold)
                if lens.expert {
                    let retries = world.state.countermelody?.retries ?? 0
                    Text(retries == 0 ? "Six trials in one take" : "Six trials · \(retries) retries")
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(Paint.sea)
                }
                if h >= 320 {
                    let unlock = !lens.expert && h > 470 ? "Six gravity trials unlocked. " : ""
                    Text(unlock + progress.hint)
                        .font(.system(size: 14)).foregroundColor(.white)
                        .multilineTextAlignment(.center).frame(maxWidth: min(w - 70, 294))
                }
            } else if h > 440 {
                VStack(spacing: 7) {
                    if lens.padFocus != nil {
                        Text("D-pad to choose · Bottom to select")
                        Text("Left stick to run · Right stick to look")
                        Text("Bottom to jump · Right trigger for gravity")
                    } else if lens.keyboardControls {
                        Text("Click the game  ·  WASD to move")
                        Text("Space to jump  ·  Drag to look")
                        Text("F or right click for gravity  ·  1–4 for tools")
                    } else if touchHints {
                        Text("Drag to look  ·  Move with the stick")
                        Text("Tap Jump · Hold the gravity tool")
                        Text(lens.expert ? "Retry returns to the last ring" : "Switch cycles through four tools")
                    } else {
                        Text("Drag to look  ·  Stick or WASD to run")
                        Text("Space to jump  ·  Hold F for gravity")
                        Text(lens.expert ? "R to retry the trial" : "1 – 4 to switch tools  ·  R to return")
                    }
                }.font(.system(size: 14, weight: .medium)).foregroundColor(.white)
            }
            actions(spacing: w < 360 ? 4 : 10) {
                if lens.stage == .complete {
                    let inset: CGFloat = w < 360 ? 7 : 12
                    small(.countermelody, "Countermelody", highlight: true, inset: inset)
                    small(.encore, "Encore", inset: inset)
                    small(.explore, "Explore", inset: inset)
                } else {
                    FlightButton("Resume", main: true) { lens.transition(.exploring) }
                        .padItem(.resume, lens)
                    FlightButton("Checkpoint") { lens.choose(.checkpoint, in: world) }
                        .padItem(.checkpoint, lens)
                }
            }
            actions(spacing: 6) {
                if world.recording.duration > 0 {
                    small(.theater, "Theater", highlight: true)
                }
                small(.mute, lens.muted ? "Sound on" : "Mute")
                small(.title, "Title screen")
            }
        }.padding(narrow ? 10 : compact ? 15 : 28).background(Paint.night.opacity(0.95)).cornerRadius(28)
    }
}

struct FlightTitle: View {
    let size: CGFloat
    var body: some View {
        VStack(spacing: size * 0.015) {
            HStack(spacing: size * 0.039) {
                ZStack {
                    Circle().stroke(Paint.cream, lineWidth: 0.16 * size)
                        .frame(width: 0.737 * size, height: 0.737 * size)
                    Ellipse().stroke(Paint.gold, lineWidth: size * 0.025)
                        .frame(width: 1.1 * size, height: 0.28 * size)
                        .rotationEffect(.degrees(-31))
                    Circle().fill(Paint.gold).frame(width: size * 0.128, height: size * 0.128)
                        .offset(x: -0.41 * size, y: 0.275 * size)
                }.frame(width: 0.846 * size, height: 0.86 * size)
                Text("RBIT").tracking(size * 0.018)
                    .font(.system(size: size, weight: .black, design: .rounded)).foregroundColor(Paint.cream)
            }
            Text("THE LOST CHORD").tracking(size * 0.048)
                .font(.system(size: size * 0.146, weight: .heavy))
                .foregroundColor(Paint.gold)
        }.accessibilityLabel("Orbit, The Lost Chord").allowsHitTesting(false)
    }
}

struct FlightButton: View {
    let name: String
    var main = false
    let compact: Bool
    let go: () -> Void
    init(_ name: String, main: Bool = false, compact: Bool = false, _ go: @escaping () -> Void) {
        self.name = name
        self.main = main
        self.compact = compact
        self.go = go
    }
    var body: some View {
        Button(action: go) {
            HStack(spacing: 14) {
                Text(name).font(.system(size: main ? 17 : 14, weight: .bold, design: .rounded)).lineLimit(1)
                if main && name == "Begin flight" {
                    Text("→").font(.system(size: 23, weight: .bold))
                }
            }.foregroundColor(main ? Paint.night : Paint.cream)
                .padding(.horizontal, main && !compact ? 26 : 16).frame(height: main ? 52 : 46)
                .background(main ? Paint.gold : Color.white.opacity(0.13)).cornerRadius(28)
        }.buttonStyle(.plain)
    }
}
#endif
