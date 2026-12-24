// The Isomer site's front page: a post about where Isomer is going (your Swift
// app, everywhere) and how it gets there, itself a Swift app written against
// Apple's API and compiled to wasm, with the example apps embedded
// INLINE as subviews (the same Counter / 2048 / Pokédex sources every example
// app ships) inside framed cards you can use and scroll past. The pencil in
// each card's corner (and in the page's corner) opens the Playground on that
// source; the page's host handles the commands (`template:<name>`, `edit`,
// `playground`).

import SwiftUI
import Isomer

@main
struct SplashApp: App {
    var body: some Scene { WindowGroup { SplashPage() } }
}

struct SplashPage: View {
    @State private var command = ""
    @State private var commandCount = 0
    /// The Pokédex's caught record (kept in the app's Application Support).
    @State private var pokedex = PokedexStore()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                header
                section("The goal") {
                    Para("Take an app written for iPhone and Mac and build it for the web, Android, Linux and Windows, ideally without changing a line. Not only its screens: its networking, files, data, graphics and maps too.")
                    Para("Isomer gets there by filling in Apple's frameworks where Apple doesn't ship them. On iOS and macOS your app uses Apple's own SwiftUI, Foundation and Metal. Everywhere else the same imports find open versions with the same interfaces, written in Swift. There is no second language to learn and no second app to keep in step.")
                    Para("This page is one of those apps, running as WebAssembly in your browser. So are the examples below. Try them, then press a pencil to open the source in the Playground.")
                    DemoCard(title: "Counter", template: "Counter", note: "State and a button: the smallest app.", send: send) {
                        NavigationStack { CounterScreen() }
                    }
                }
                section("The whole app, not just its views") {
                    Para("An app is more than its interface, so Isomer is more than SwiftUI. Foundation brings URLSession, FileManager and UserDefaults. Observation and Combine carry your model's changes. There are Isomer versions of MapKit, Core Location, Core Graphics, PhotosUI and AVFoundation's microphone input as well, each covering part of Apple's and growing. SQLite and gRPC in Swift take the same app down to its database and out to its server.")
                    Para("The Pokédex loads its list and artwork with URLSession, and remembers which Pokémon you have caught in a file in Application Support. Here that file is in your browser's storage. In the native apps it is on disk. The code is the same.")
                    DemoCard(title: "Pokédex", template: "Pokédex", note: "URLSession, and a file in Application Support.", send: send) {
                        NavigationStack { PokedexScreen() }.environment(pokedex)
                    }
                }
                section("At home on each platform") {
                    Para("Your SwiftUI views become the platform's own components: the DOM on the web, as on this page, and Jetpack Compose on Android. Text fields, scrolling and navigation bars are the real ones, so they behave as people there expect.")
                    Para("Or Isomer draws every pixel itself, with one look on every platform. That is how your app runs on Linux and Windows.")
                    DemoCard(title: "2048", template: "2048", note: "Drag gestures, GeometryReader and withAnimation. Swipe the board.", send: send) {
                        NavigationStack { Game2048Screen() }
                    }
                }
                section("Your Metal code comes too") {
                    Para("Apps that draw for themselves can keep doing it. Isomer Metal offers Metal's API away from Apple's platforms, over WebGPU in the browser, OpenGL ES on Android and Direct3D 11 on Windows. Isomer's own renderer is built on it, and so is SwiftMap, an OpenStreetMap view for Isomer apps.")
                }
                section("Ship it compiled, change it live") {
                    Para("Compiled, your Swift links straight into the app for native performance. The same source also builds to WebAssembly, which a running iOS or Android app can load. That is what makes hot reload possible, and it lets an installed app pick up a new version of a feature as you publish it.")
                }
                section("Where it is today") {
                    Para("Isomer is experimental and in early development. Each framework covers part of Apple's, so most apps will need some changes for now. UIKit, AppKit and Objective-C are not planned. We bring real apps across, fix what they run into, and aim for fewer changes each time.")
                }
                section("Try it") {
                    Para("The Playground compiles Swift right in your browser. Describe an app and its agent writes it, builds it, fixes its own errors and runs it. Or open this page's source and change it.")
                    HStack(spacing: 12) {
                        Button { send("playground") } label: { Label("Open the Playground", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                        Button { send("edit") } label: { Label("Edit this page", systemImage: "pencil") }
                            .buttonStyle(.bordered)
                    }
                }
                section("Get the apps") {
                    Para("The Playground is also an app of its own, and Isomer's Storybook shows what the framework draws, component by component. Both are free and open source.")
                    GetRow(platform: "Web", note: "Nothing to install.",
                           title: "Open the Storybook", address: "https://attilathefun.github.io/isomer/",
                           openPlayground: { send("playground") })
                    GetRow(platform: "Mac", note: "A signed and notarized disk image comes with each release.",
                           title: "Playground releases", address: "https://github.com/AttilaTheFun/playground/releases/latest")
                    GetRow(platform: "Android", note: "Not on Google Play. Each release has an APK, which Android asks you to allow.",
                           title: "Playground releases", address: "https://github.com/AttilaTheFun/playground/releases/latest")
                    GetRow(platform: "iPhone and iPad", note: "Not on the App Store. For now, build it from source with your own Apple team.",
                           title: "Playground on GitHub", address: "https://github.com/AttilaTheFun/playground")
                    GetRow(platform: "Linux and Windows", note: "No downloads yet. The apps build from source.",
                           title: "Isomer on GitHub", address: "https://github.com/AttilaTheFun/isomer")
                }
                footer
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            // The page's own pencil: this file, in the Playground.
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
            Text("Isomer").font(.system(size: 44, weight: .bold))
            Text("Your Swift App Everywhere").font(.system(size: 26, weight: .semibold)).foregroundColor(.secondary)
            Text("This website is a Swift app. You can edit it and recompile it without leaving the page.")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.accentColor)
                .padding(.top, 4)
            Button { send("playground") } label: { Label("Open the Playground", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
                .padding(.vertical, 4)
            HStack(spacing: 20) {
                Link("Isomer on GitHub", destination: URL(string: "https://github.com/AttilaTheFun/isomer")!)
                Link("Playground on GitHub", destination: URL(string: "https://github.com/AttilaTheFun/playground")!)
            }
            .font(.system(size: 15))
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
            Text("Isomer · Your Swift app on iOS, macOS, the web, Android, Linux and Windows")
                .font(.footnote).foregroundColor(.secondary)
        }
    }
}

/// A paragraph of the post.
struct Para: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 17)).lineSpacing(5)
    }
}

/// Where to get the apps on one platform, and what to expect there.
struct GetRow: View {
    let platform: String
    let note: String
    let title: String
    let address: String
    /// Opens the Playground beside this page, where it is one of the choices.
    var openPlayground: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(platform).font(.system(size: 17, weight: .semibold))
            Text(note).font(.system(size: 15)).foregroundColor(.secondary)
            if let openPlayground {
                Button("Open the Playground", action: openPlayground)
                    .buttonStyle(.borderless)
                    .font(.system(size: 15))
            }
            Link(title, destination: URL(string: address)!).font(.system(size: 15))
        }
    }
}

/// An example app embedded inline: the screen inside a phone-sized, rounded,
/// bordered card, usable in place, with a pencil that opens its source in
/// the Playground.
struct DemoCard<Content: View>: View {
    let title: String
    let template: String
    let note: String
    let send: (String) -> Void
    let content: Content

    init(title: String, template: String, note: String, send: @escaping (String) -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.template = template
        self.note = note
        self.send = send
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(height: 560)
                .clipShape(RoundedRectangle(cornerRadius: 28))
                // No shadow for now: isomer (to 0.76) draws it with a filter, for
                // which the iPhone's Safari paints a stray rectangle over
                // the page's headline (#120).
                .overlay(RoundedRectangle(cornerRadius: 28).stroke(Color.gray.opacity(0.35), lineWidth: 1))
                .frame(maxWidth: 400)
            // The pencil sits beside the note, not over the example: the
            // example's own bar has the top-trailing corner (2048's new-game
            // button lives there), and a page control laid over an app's
            // control is two things in one place.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(note).font(.footnote).foregroundColor(.secondary)
                Spacer(minLength: 0)
                Button { send("template:" + template) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Edit \(title) in the Playground")
                    .accessibilityIdentifier("edit-" + template)
            }
            .frame(maxWidth: 400)
        }
        .padding(.vertical, 6)
    }
}
