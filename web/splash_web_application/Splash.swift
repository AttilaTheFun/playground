// Also the editable “This website” template. Keep the page self-contained
// so it runs in the same SDK as a reader's projects.
import Foundation
import SwiftUI
import Isomer

@main
struct SplashApp: App {
    var body: some Scene { WindowGroup { SplashPage() } }
}

struct SplashPage: View {
    @Environment(\.colorScheme) private var scheme
    @State private var command = ""
    @State private var commandCount = 0
    @State private var count = 0
    @State private var icon: URL?

    private let repository = "https://github.com/AttilaTheFun/playground"
    private var dark: Bool { scheme == .dark }
    private var background: Color {
        dark ? Color(red: 0.09, green: 0.095, blue: 0.13) : Color(red: 0.89, green: 0.87, blue: 0.88)
    }
    private var ink: Color { dark ? .white : Color(red: 0.10, green: 0.10, blue: 0.15) }
    private var accent: Color {
        dark ? Color(red: 0.55, green: 0.80, blue: 1) : Color(red: 0.04, green: 0.30, blue: 0.65)
    }
    private var rule: some View { Rectangle().fill(ink.opacity(0.17)).frame(height: 1) }

    private func download(_ file: String) -> String {
        // A local build or a project running in the editor has no release of its own.
        let environment = ProcessInfo.processInfo.environment
        guard environment["ISOMER_BUNDLE_IDENTIFIER"] == "dev.isomer.splash",
              let version = environment["ISOMER_BUNDLE_SHORT_VERSION"],
              !version.isEmpty, !version.hasSuffix(".0") else { return repository + "/releases/latest" }
        return repository + "/releases/download/v\(version)/Playground-\(version)-\(file)"
    }

    private func send(_ value: String) {
        commandCount += 1
        command = value + "#" + String(commandCount)
    }

    private func link(_ title: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(ink).padding(.vertical, 12)
        }.buttonStyle(.plain)
    }

    private func header(_ compact: Bool) -> some View {
        HStack(spacing: 10) {
            if !compact, let icon {
                AsyncImage(url: icon) { $0.resizable() } placeholder: { Color.clear }
                    .frame(width: 38, height: 38).cornerRadius(10)
            }
            Text("Playground").font(.system(size: compact ? 21 : 25, weight: .bold)).tracking(-0.8)
            Spacer()
            link("GitHub", repository)
            Button { send("edit") } label: {
                Image(systemName: "pencil").font(.system(size: 18)).frame(width: 40, height: 44)
            }
            .buttonStyle(.plain).accessibilityLabel("Edit this page").accessibilityIdentifier("edit-page")
        }.frame(height: compact ? 66 : 86)
    }

    private func introduction(_ width: CGFloat, compact: Bool) -> some View {
        let size: CGFloat = min(compact ? 54 : 86, width * 0.15)
        return VStack(alignment: .leading, spacing: compact ? 14 : 23) {
            (Text("Swift in your\nbrowser") + Text(".").foregroundColor(accent))
                .font(.system(size: size, weight: .bold)).tracking(-size * 0.05)
                .accessibilityAddTraits(.isHeader)
            Text("Write, build and run SwiftUI apps in a small IDE powered by Isomer. The Swift compiler runs on your device.")
                .font(.system(size: compact ? 17 : 20)).lineSpacing(4)
            Button { send("playground") } label: {
                Text("Open Playground →").font(.system(size: 17, weight: .semibold))
                    .foregroundColor(background).padding(.horizontal, 22).padding(.vertical, 15)
                    .background(RoundedRectangle(cornerRadius: 14).fill(ink))
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: width < 340 ? 12 : 22) {
                    link("iPhone & iPad", download("ios.ipa"))
                    link("Mac", download("macos.dmg"))
                    link("Android", download("android.apk"))
                }
                Text("Re-sign the IPA with your Apple ID to install on your own iPhone or iPad.")
                    .font(.system(size: 13)).foregroundColor(ink.opacity(0.72))
            }
        }.frame(width: width, alignment: .leading)
    }

    // The button below runs exactly the counter shown in the snippet.
    private func preview(_ width: CGFloat) -> some View {
        let keyword = Color(red: 1, green: 0.52, blue: 0.69)
        let type = Color(red: 0.48, green: 0.85, blue: 1)
        let literal = Color(red: 1, green: 0.78, blue: 0.49)
        func token(_ source: String, _ color: Color = .white) -> Text {
            Text(verbatim: source).foregroundColor(color)
        }
        let inset: CGFloat = width < 420 ? 17 : 30
        return VStack(alignment: .leading, spacing: 0) {
            Text("Counter.swift").font(.system(size: 14, weight: .semibold)).opacity(0.8)
                .padding(inset)
            Rectangle().fill(Color.white.opacity(0.16)).frame(height: 1)
            (token("@State", literal) + token(" var", keyword) + token(" count = 0\n\n") +
                token("var ", keyword) + token("body: ") + token("some ", keyword) +
                token("View", type) + token(" {\n    ") + token("Button", type) +
                token("(") + token(#""Taps: \(count)""#, literal) +
                token(") {\n        count += 1\n    }\n}"))
                .font(.system(size: min(19, width / 26), design: .monospaced)).lineSpacing(6).padding(inset)
            HStack {
                Text("Preview").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Taps: \(count)") { count += 1 }.buttonStyle(.borderedProminent)
            }
            .padding(inset).background(Color.white.opacity(0.08))
        }
        .frame(width: width, alignment: .leading).foregroundColor(.white)
        .background(Color(red: 0.105, green: 0.13, blue: 0.21)).cornerRadius(22)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(1200, proxy.size.width * (proxy.size.width < 650 ? 0.91 : 0.88))
            let compact = width < 800
            ZStack {
                background
                ScrollView {
                    VStack(spacing: 0) {
                        header(compact)
                        rule
                        if compact {
                            let column = min(width, 530)
                            introduction(column, compact: true).padding(.vertical, 26)
                            preview(column).padding(.bottom, 32)
                        } else {
                            HStack(spacing: width * 0.07) {
                                introduction(width * 0.46, compact: false)
                                preview(width * 0.47)
                            }.padding(.vertical, min(85, width * 0.06))
                        }
                        rule
                        HStack(spacing: 16) {
                            link("Three · 3D graphics ↗", "https://attilathefun.github.io/three/")
                            Spacer()
                            link("Isomer · SwiftUI ↗", "https://attilathefun.github.io/isomer/")
                        }.padding(.vertical, 9)
                    }.frame(width: width).frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundColor(ink)
        .onOpenURL { icon = URL(string: "assets/Playground-1024.png", relativeTo: $0)?.absoluteURL }
        .platformCommand("splash", command, on: .wasm)
    }
}
