// Where Shaker's platforms differ, all in one place: the rest of the
// shared app has no `#if`. Two kinds of difference are here:
//
// - Apple's own SwiftUI differs between the iPhone and the Mac (no full-screen
//   cover, inline titles or autocapitalization on the Mac; its Settings is a
//   window, and it can't be shaken);
// - Isomer's SwiftUI has host views Apple's doesn't (`PlatformViewRepresentable`:
//   the web page's code editor and run surface), which the Apple apps' hosts
//   provide themselves (ShakerSurfaces), and a detail column that gets its
//   bar only inside a stack.

import Foundation
import Isomer
import SwiftUI
#if os(Linux)
import ShakerSourceLinks

struct SourcePageText: View {
    let page: SourcePage

    var body: some View {
        let blocks = page.blocks
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.indices), id: \.self) { i in
                Text(verbatim: blocks[i].replacingOccurrences(of: "\0", with: "␀"))
                    .font(.system(size: 13, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct SourcePageControls: View {
    let page: SourcePage
    @Binding var index: Int

    var body: some View {
        HStack {
            Button("Previous") { index = page.index - 1 }.disabled(page.index == 0)
            Spacer()
            Text("Page \(page.index + 1) of \(page.count)").font(.caption)
            Spacer()
            Button("Next") { index = page.index + 1 }.disabled(page.index + 1 == page.count)
        }
    }
}
#endif

enum PlatformTraits {
    static var systemSearch: Bool {
        #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
        true
        #else
        false
        #endif
    }
    /// Whether Settings is a button in the sidebar's bar: everywhere but the
    /// Mac, whose Settings is a window (⌘,).
    static var settingsInToolbar: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }
}

extension View {
    /// The project list's style: the Mac's sidebar, an inset grouped list elsewhere.
    @ViewBuilder
    func projectListStyle() -> some View {
        #if os(macOS)
        listStyle(.sidebar)
        #else
        listStyle(.insetGrouped)
        #endif
    }

    /// An inline navigation title where the platform has one.
    @ViewBuilder
    func inlineTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// A field for keys and ids: no autocorrection or capitals.
    @ViewBuilder
    func plainTextEntry() -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #endif
    }

    /// A run full screen; on the Mac, which has no full-screen cover, a sheet
    /// near the window's size (a run is an app of its own).
    @ViewBuilder
    func fullScreenCoverOrSheet<Cover: View>(isPresented: Binding<Bool>, @ViewBuilder cover: @escaping () -> Cover) -> some View {
        #if os(macOS)
        sheet(isPresented: isPresented) { cover().windowSheetFrame(minWidth: 1100, minHeight: 720) }
        #else
        fullScreenCover(isPresented: isPresented, content: cover)
        #endif
    }

    /// A sheet's least size where a sheet is sized to its content (the Mac:
    /// a run, a web page or a code editor has no size of its own); nothing
    /// elsewhere, where a sheet fills its column or the screen.
    @ViewBuilder
    func windowSheetFrame(minWidth: CGFloat, minHeight: CGFloat) -> some View {
        #if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
        #else
        self
        #endif
    }

    /// A shake to leave a run, everywhere but the web page: iOS's Safari
    /// would ask the reader for motion access at their first tap, and the
    /// page has a Stop bar and Esc.
    @ViewBuilder
    func leavesRunOnShake(perform action: @escaping () -> Void) -> some View {
        #if os(WASI)
        self
        #else
        onShake(perform: action)
        #endif
    }

    /// A run's Stop button where it can't be left with a shake (the Mac).
    @ViewBuilder
    func stopButtonWhereNoShake(action: @escaping () -> Void) -> some View {
        #if os(macOS)
        overlay(alignment: .bottomTrailing) {
            Button("Stop", action: action)
                .keyboardShortcut(.cancelAction)
                .padding(10)
                .accessibilityIdentifier("stop-run")
        }
        #else
        self
        #endif
    }
}

/// A page's container: Apple's SwiftUI gives the detail column its bar
/// (a nested stack strips it on a collapsed phone and squeezes the Mac's
/// sidebar); Isomer's gives a column a bar only inside a stack.
struct Barred<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
        content()
        #else
        NavigationStack { content() }
        #endif
    }
}

/// A line for the tests' log readers: the unified log on Apple platforms
/// (where `print` is not kept), standard output elsewhere.
func shakerLog(_ line: String) {
    #if os(iOS) || os(macOS)
    NSLog("%@", line)
    #else
    print(line)
    #endif
}

/// The code editor when the host has none of its own (ShakerSurfaces):
/// the page's highlighted one (a host view: `codeeditor` in the renderer),
/// a monospaced TextEditor everywhere else (Android's draws the app's font
/// since isomer 0.69).
struct BuiltInCodeEditor: View {
    @Binding var text: String
    let fileName: String

    #if os(Linux)
    @State private var pageIndex = 0
    // Remove with the Isomer Linux text input fix. In 0.86.1 a focused
    // editor copies only the first 1,023 bytes into a C string.
    private var readOnly: Bool { text.utf8.count > 1000 || text.utf8.contains(0) }
    #endif

    var body: some View {
        #if os(WASI)
        if ProcessInfo.processInfo.environment["ISOMER_RENDERER_ACTIVE"] == "MetalRenderer" {
            // The highlighted editor uses a DOM host view.
            TextEditor(text: $text).font(.system(size: 13, design: .monospaced))
                .accessibilityIdentifier("editor")
        } else {
            CodeEditor(text: $text, fileName: fileName)
                .accessibilityIdentifier("editor")
        }
        #elseif os(Linux)
        if readOnly {
            let page = SourcePage(text, index: pageIndex)
            VStack(alignment: .leading) {
                Text("Read-only on Linux. This editor can safely edit up to 1,000 bytes without null characters.")
                    .font(.footnote)
                if page.count > 1 { SourcePageControls(page: page, index: $pageIndex) }
                ScrollView {
                    SourcePageText(page: page)
                }.id(page.index)
            }
        } else {
            // Reject late input if an external refresh replaced the file.
            TextEditor(text: Binding(get: { text }, set: { if !readOnly { text = $0 } }))
                .font(.system(size: 13, design: .monospaced))
        }
        #else
        TextEditor(text: $text).font(.system(size: 13, design: .monospaced))
        #endif
    }
}

/// The run surface when the host has none of its own: the page's (a host
/// view the page mounts the running build into); none on Apple's platforms,
/// whose hosts always give theirs.
struct BuiltInRunSurface: View {
    let onStopped: () -> Void

    var body: some View {
        #if os(iOS) || os(macOS)
        Placeholder(text: "This host has no run surface")
        #else
        RunSurface(onStopped: onStopped)
        #endif
    }
}

#if os(WASI)
/// The web code editor: a host view the DOM renderer draws as a textarea
/// over a syntax-highlighted underlay (`codeeditor` in dom_renderer.js), the
/// same shape as the Apple apps' editor (apple/host/CodeEditor.swift).
struct CodeEditor: PlatformViewRepresentable {
    let text: Binding<String>
    let fileName: String

    init(text: Binding<String>, fileName: String) {
        self.text = text
        self.fileName = fileName
    }

    var kind: String { "codeeditor" }
    var value: String { text.wrappedValue }
    var parameters: [String: String] { ["lang": fileName.hasSuffix(".swift") ? "swift" : "plain"] }
    func onValueChanged(_ value: String) { text.wrappedValue = value }
}
#endif

#if !(os(iOS) || os(macOS))
/// The page's run surface: the host mounts the running build's DOM into
/// this element (index.html's `isoSurfaceMount`), and reports "stopped"
/// when its Stop bar ends the run.
struct RunSurface: PlatformViewRepresentable {
    let onStopped: () -> Void

    var kind: String { "surface" }
    var value: String { "run" }
    func onValueChanged(_ value: String) {
        if value == "stopped" { onStopped() }
    }
}
#endif
