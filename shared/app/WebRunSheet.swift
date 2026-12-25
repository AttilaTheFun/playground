// "Run on the web": the page a host serves the last build at (the iPhone's
// and the Mac's WebRunServer, Android's), in the Isomer module's web view
// (WKWebView on Apple platforms, android.webkit.WebView on Android), the
// same sheet everywhere a host serves one. The page runs the build with the
// platform's own WebAssembly engine and draws it with the DOM renderer.
//
// The web view keeps nothing on disk (`ephemeral`), so a run's web storage
// does not outlive it. On Apple, what persistent web runs before this kept
// for the server's address (127.0.0.1) is cleared once.

import Isomer
import SwiftUI

struct WebRunSheet: View {
    let url: URL?
    /// The project's name, the sheet's title.
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // Isomer's, by name: WebKit has a SwiftUI WebView of its own
            // where both are imported. Ephemeral: the run's web storage is
            // its own and gone when the view goes.
            Isomer.WebView(url: url, ephemeral: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("web-run")
                // Where the page comes from: the app's own server, on this
                // device alone.
                .safeAreaInset(edge: .bottom) {
                    if let url {
                        Text("\(url.host ?? ""):\(url.port.map(String.init) ?? "")")
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .padding(.vertical, 4)
                    }
                }
                .navigationTitle(title)
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("web-run-done")
                    }
                }
        }
        // The Mac sizes a sheet to its content, and a web view has none.
        .windowSheetFrame(minWidth: 1000, minHeight: 720)
        .task { await Self.clearLegacyPersistedData() }
    }

    /// Web runs before this kept their storage on disk under the server's
    /// address. Now the view is ephemeral, so clear that once (Apple only,
    /// where a persistent store existed). Crash-safe: the mark is set only
    /// after the clear finishes, so an interrupted clear runs again.
    static func clearLegacyPersistedData() async {
        #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
        let mark = "cleared-legacy-web-run-data"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: mark) else { return }
        await WebViewSupport.removePersistedData(forHost: "127.0.0.1")
        defaults.set(true, forKey: mark)
        #endif
    }
}
