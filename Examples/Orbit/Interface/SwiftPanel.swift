#if os(WASI)
import Foundation
import Isomer
import SwiftUI

struct SwiftPanel: View {
    let session: SwiftSession
    let world: Expedition
    let w: CGFloat
    let h: CGFloat
    private var wide: Bool { w >= 920 }
    private var compactReader: Bool { session.link == .editor && (w < 290 || h < 295) }
    private var width: CGFloat { min(525, wide ? w * 0.46 : w - 16) }
    private var height: CGFloat { min(580, h - (h > 650 ? 116 : 16)) }
    private var textWidth: CGFloat { width - (compactReader ? 12 : 26) }
    private var showExchange: Bool {
        session.pendingLink == nil && session.link != .reviewing && session.link != .armed
    }
    private var showOpenInShaker: Bool { session.canOpenShaker && !session.browsing && showExchange }
    private var stackedTitle: Bool {
        showOpenInShaker && (textWidth < 375 || session.selected != FlightRemix.path)
    }
    private var lines: CGFloat {
        if compactReader { return max(38, h - (session.browsing ? 128 : 111)) }
        return max(84, height - (session.browsing ? 130 : 235)) - (stackedTitle ? 27 : 0)
    }

    var body: some View {
        ZStack {
            if !wide || session.pendingLink != nil {
                Color.black.opacity(0.44).frame(width: w, height: h).contentShape(Rectangle())
                    .onTapGesture {}
            }
            VStack(spacing: compactReader ? 4 : 7) {
                header
                if session.browsing {
                    browser
                } else {
                    source
                    // The inline editor already displays the compiler status.
                    // Leave space for Done and sharing on a rotated phone.
                    if !compactReader {
                        footer
                    } else if session.share.isEmpty {
                        exchange
                    } else {
                        SmallButton("Back") { session.hideShare() }
                    }
                }
            }
            .frame(width: textWidth).padding(compactReader ? 6 : 13)
            .background(Paint.night.opacity(0.98)).cornerRadius(22)
            .offset(x: wide ? (width-w)/2 + 14 : 0)
        }.frame(width: w, height: h)
    }

    private var title: some View {
        Text(session.browsing ? "Examples" : (session.pendingLink == nil ? session.fileName : "Shared remix"))
            .font(.system(size: width < 350 ? 14 : 16, weight: .bold))
            .lineLimit(1).foregroundColor(Paint.cream)
    }

    @ViewBuilder private var header: some View {
        HStack(spacing: 6) {
            SmallButton(session.browsing ? "Back" : "Files") { session.browsing.toggle() }
            if !stackedTitle && (!compactReader || textWidth > 264) { title }
            Spacer(minLength: 0)
            // Tab reaches this action before the editor captures it for indentation.
            if showOpenInShaker {
                SmallButton("Open in Shaker") { session.openInShaker(world.state) }
                    .opacity(session.canShare ? 1 : 0.5).disabled(!session.canShare)
            }
            if session.pendingLink == nil {
                SmallButton("Done") { session.close() }
            } else {
                SmallButton("Original") { session.decline() }
            }
        }
        if stackedTitle { title.frame(width: textWidth, height: 20) }
    }

    @ViewBuilder private var browser: some View {
        TextField("Find Swift files", text: Binding(get: { session.search }, set: { session.search = $0 }))
            .padding(8).background(Color.white.opacity(0.11)).cornerRadius(8)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(session.filtered, id: \.self) { path in
                    Button(action: {
                        session.selected = path
                        session.browsing = false
                    }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(path.split(separator: "/").last.map(String.init) ?? path)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(path == FlightRemix.path ? Paint.gold : Paint.cream)
                            Text(path).font(.system(size: 11)).foregroundColor(Paint.sea)
                                .lineLimit(1)
                        }.frame(width: textWidth - 4, height: 50, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.frame(width: textWidth, height: lines)
    }

    @ViewBuilder private var source: some View {
        if !session.share.isEmpty {
            TextEditor(text: .constant(session.share))
                .frame(width: textWidth, height: lines)
        } else if session.editable {
            LiveSwiftEditor(text: Binding(get: { session.draft }, set: { session.edit($0) }))
                .frame(width: textWidth, height: lines)
                .cornerRadius(11)
        } else {
            OrbitListing(source: session.text, width: textWidth)
                .frame(width: textWidth, height: lines).cornerRadius(11)
                .id(session.selected)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if session.selected != FlightRemix.path {
                HStack {
                    Text("Read only").font(.system(size: 13)).foregroundColor(Paint.sea)
                    Spacer()
                    SmallButton("Gravity.swift", highlight: true) { session.selected = FlightRemix.path }
                }
            } else {
                Text(session.status).lineLimit(2).font(.system(size: 13, weight: .medium))
                    .foregroundColor(session.problem ? Paint.gold : Paint.sea)
                    .frame(width: textWidth, height: 36, alignment: .leading)
                if session.live && height > 395 {
                    let ground = String(format: "%.2f", Double(session.active.ground))
                    let air = String(format: "%.2f", Double(session.active.air))
                    Text("Ground  " + ground + "     Air  " + air + " m/s")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(Paint.cream)
                }
                actions
            }
            if showExchange { exchange }
        }.frame(width: textWidth)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 4) {
            if !session.share.isEmpty {
                SmallButton("Back") { session.hideShare() }
            } else if let remix = session.pendingLink {
                SmallButton("Play remix", highlight: true) { session.apply() }.disabled(!session.loaded || session.busy)
                Text(remix.tuning.count == 1 ? "1 inspector change" : "\(remix.tuning.count) inspector changes")
                    .font(.system(size: 12)).foregroundColor(Paint.cream)
            } else {
                switch session.link {
                case .editor:
                    Text("Read only · Edit in Shaker").font(.system(size: 13)).foregroundColor(Paint.sea)
                case .armed:
                    SmallButton("Choose file", highlight: true) { session.pick() }
                    SmallButton("Cancel") { session.disconnect() }
                case .reviewing:
                    SmallButton("Watch file", highlight: true) { session.watch() }
                    SmallButton("Cancel") { session.disconnect() }
                case .watching:
                    SmallButton("Disconnect", highlight: true) { session.disconnect() }
                    Text("Watching Gravity.swift").font(.system(size: 12)).foregroundColor(Paint.cream)
                case .disconnected:
                    SmallButton("Apply", highlight: true) { session.apply() }
                        .disabled(!session.loaded || session.busy)
                    SmallButton("Undo") { session.step(back: true) }
                        .opacity(session.canUndo ? 1 : 0.45).disabled(!session.canUndo)
                    SmallButton("Redo") { session.step(back: false) }
                        .opacity(session.canRedo ? 1 : 0.45).disabled(!session.canRedo)
                    if width > 322 {
                        SmallButton("Air dash") { session.preset() }
                    }
                }
            }
        }
    }

    @ViewBuilder private var exchange: some View {
        HStack(spacing: 4) {
            SmallButton("Copy link", inset: compactReader ? 7 : 12) { session.copy(world.state) }
            SmallButton("Swift ZIP", inset: compactReader ? 7 : 12) { session.download(world.state) }
            if session.canLink && session.link == .disconnected {
                SmallButton("Link file") { session.arm() }
            }
        }.opacity(session.canShare ? 1 : 0.5).disabled(!session.canShare)
    }
}

/// Same DOM host and Swift tokenization as Shaker's project editor.
private struct LiveSwiftEditor: @MainActor PlatformViewRepresentable {
    let text: Binding<String>
    var kind: String { "codeeditor" }
    var value: String { text.wrappedValue }
    var parameters: [String: String] { ["lang": "swift", "a11yLabel": "Gravity.swift"] }
    func onValueChanged(_ value: String) { text.wrappedValue = value }
}

private struct OrbitListing: View {
    let source: String
    let width: CGFloat
    @State private var page = 0

    // The listing stays dark even when the browser resolves .primary to black.
    private func highlighted(_ code: String) -> Text {
        var listing = AttributedString()
        for (part, token) in SwiftHighlighter.tokens(code) {
            var run = AttributedString(part)
            run.foregroundColor = token == .plain ? Paint.cream : SwiftHighlighter.color(token, dark: true)
            listing.append(run)
        }
        return Text(listing)
    }

    var body: some View {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let pages = max(1, (lines.count + 79) / 80)
        let index = min(page, pages - 1)
        let code = lines.dropFirst(index * 80).prefix(80).joined(separator: "\n")
        VStack(spacing: 2) {
            if pages > 1 {
                HStack {
                    SmallButton("Prev") { page = max(0, index-1) }
                    Text(String(index + 1) + " of " + String(pages)).foregroundColor(Paint.cream)
                    SmallButton("Next") { page = min(pages-1, index+1) }
                }
            }
            ScrollView {
                highlighted(code)
                    .font(.system(size: 13, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(width: width - 18, alignment: .leading)
                    .padding(9)
            }.id(index)
        }.background(Color.black.opacity(0.35))
    }
}
#endif
