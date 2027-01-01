#if os(WASI) || os(Android)
import SwiftUI

/// Read the alternatives only after a user asks to preview. Changing the
/// selection dismisses a picker whose ordinals belong to the old source.
struct BrowserPreviewButton: View {
    let source: String
    let showing: Bool
    var refresh = false
    let choose: (Int) -> Void
    let stop: () -> Void
    let fail: (String) -> Void
    @State private var names: [String] = []
    @State private var choosing = false

    var body: some View {
        HStack(spacing: 12) {
            if showing {
                Button("Stop Preview", systemImage: "stop.fill", action: stop)
            }
            if !showing || refresh {
                Button(refresh ? "Refresh Preview" : "Preview", systemImage: "eye") {
                    do {
                        names = try BrowserProgram.previews(source).map(\.name)
                        if names.count == 1 { choose(0) } else { choosing = true }
                    } catch { fail(String(describing: error)) }
                }
                .help("Run a #Preview from this file")
                .onChange(of: source) { _ in choosing = false }
                .confirmationDialog("Choose a Preview", isPresented: $choosing, titleVisibility: .visible) {
                    ForEach(names.indices, id: \.self) { index in
                        Button(names[index]) { choose(index) }
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }
}

struct BrowserPreviewLayout<Content: View>: View {
    @Binding var title: String?
    let content: Content
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        GeometryReader { box in
            let size = box.size
            let stacked = sizeClass == .compact && size.width < 530
            let layout = stacked ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                content
                panel
            }
            .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder private var panel: some View {
        if let title {
            Divider()
            VStack {
                Text(title).font(.headline).lineLimit(2).help(title)
                RunSurfaceView { self.title = nil }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

#endif

#if os(WASI)
/// A launched app has its own presentation and controls. An inline
/// #Preview uses just the run surface alongside its source.
struct BrowserRun: View {
    let title: String
    let leave: () -> Void
    let stopped: () -> Void
    @State private var inspecting = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        // Keep the mounted run in the same column when the inspector opens.
        HStack(spacing: 0) {
            run.frame(maxWidth: .infinity, maxHeight: .infinity)
            if inspecting && sizeClass == .regular {
                Divider()
                inspectorPanel.frame(width: 340)
            }
        }
        .inspector(isPresented: Binding(
            get: { sizeClass == .compact && inspecting },
            set: { if sizeClass == .compact { inspecting = $0 } }
        )) { inspectorPanel }
    }

    private var inspectorPanel: some View {
        BrowserRunInspector { inspecting = false }
    }

    private var run: some View {
        NavigationStack {
            RunSurfaceView(onStopped: stopped)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(title)
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button(action: leave) { Image(systemName: "xmark") }
                            .accessibilityLabel("Stop")
                            .accessibilityIdentifier("stop-run")
                            .help("Stop running the app")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { inspecting.toggle() } label: { Image(systemName: "sidebar.right") }
                            .accessibilityLabel(inspecting ? "Hide Inspector" : "Show Inspector")
                            .accessibilityIdentifier("run-inspector")
                            .help(inspecting ? "Hide Inspector" : "Show Inspector")
                    }
                }
        }
    }
}

private struct BrowserRunInspector: View {
    let dismiss: () -> Void
    @State private var tree = ""
    @State private var log = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Inspector").font(.headline)
                Spacer()
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh Inspector")
                if sizeClass == .compact { Button("Done", action: dismiss) }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Run Log").font(.headline)
                    Text(verbatim: log).font(.system(size: 12, design: .monospaced))
                    Text("View Hierarchy").font(.headline)
                    Text(verbatim: tree).font(.system(size: 12, design: .monospaced))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .inspectorColumnWidth(340)
        .onAppear { refresh() }
    }

    private func refresh() {
        guard let host = ShakerHost.service else { return }
        tree = String(host.uiTree().prefix(16_384))
        log = String(host.logs().suffix(8_192))
    }
}
#endif
