// The Playground site's front page: a short page saying what the repository
// is — an interactive development environment for Swift apps built with
// Isomer — with a link to the repository and to each Playground app (the web
// client at app/, and the iPhone, Mac and Android builds on the releases
// page). It is itself a small Swift app compiled to wasm; the pencil opens it
// in the Playground, so it is also the "This website" template. Commands go
// through platformCommand("splash", …) (index.html handles them).

import SwiftUI
import Isomer

@main
struct SplashApp: App {
    var body: some Scene { WindowGroup { SplashPage() } }
}

struct SplashPage: View {
    @State private var command = ""
    @State private var commandCount = 0

    private let repository = "https://github.com/AttilaTheFun/playground"
    private let releasesLatest = "https://github.com/AttilaTheFun/playground/releases/latest"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                section("Get the Playground") {
                    GetRow(platform: "Web", note: "Runs in your browser. Nothing to install.",
                           action: ("Open in your browser", { send("playground") }))
                    GetRow(platform: "iPhone and iPad", note: "Each release has an IPA. It isn't on the App Store, so you sign it yourself with your own Apple account before installing.",
                           link: ("Latest release", releasesLatest))
                    GetRow(platform: "Mac", note: "A signed, notarized disk image comes with each release.",
                           link: ("Latest release", releasesLatest))
                    GetRow(platform: "Android", note: "Not on Google Play. Each release has an APK, which Android asks you to allow.",
                           link: ("Latest release", releasesLatest))
                }
                footer
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            // The page's own pencil: opens this file in the Playground.
            Button { send("edit") } label: { Image(systemName: "pencil") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Edit this page")
                .accessibilityIdentifier("edit-page")
                .padding(14)
        }
        .platformCommand("splash", command, on: .wasm)
    }

    private func send(_ value: String) {
        // A distinct value each time, so repeated commands are delivered.
        // (A counter, not the epoch in ms: Int is 32-bit on wasm.)
        commandCount += 1
        command = value + "#" + String(commandCount)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Playground").font(.system(size: 44, weight: .bold))
            Text("An interactive development environment for Swift apps built with Isomer.")
                .font(.system(size: 20, weight: .semibold)).foregroundColor(.secondary)
            Text("Write a Swift app and run it right in your browser, or get the app for your platform. Its agent can build and fix an app for you, or open any project and edit it yourself.")
                .font(.system(size: 17)).lineSpacing(5)
            Button { send("playground") } label: { Label("Open in your browser", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .padding(.vertical, 4)
            Link("Playground on GitHub", destination: URL(string: repository)!).font(.system(size: 15))
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 26, weight: .bold))
            content()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Playground · an Isomer app for iPhone, iPad, Mac, Android and the web")
                .font(.footnote).foregroundColor(.secondary)
        }
    }
}

/// Where to get the Playground on one platform, and what to expect there. It
/// shows either an in-page action (the web client) or a link (a release).
struct GetRow: View {
    let platform: String
    let note: String
    var action: (title: String, run: () -> Void)? = nil
    var link: (title: String, address: String)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(platform).font(.system(size: 17, weight: .semibold))
            Text(note).font(.system(size: 15)).foregroundColor(.secondary)
            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(.borderless)
                    .font(.system(size: 15))
            }
            if let link {
                Link(link.title, destination: URL(string: link.address)!).font(.system(size: 15))
            }
        }
    }
}
