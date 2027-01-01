#if os(macOS) && canImport(ShakerProjectLibrary)
import Foundation
import ShakerWorkspace
import SwiftUI

/// The same window-scoped commands appear in the app and its hosted editor.
@MainActor enum ProjectNavigationButtons {
    static func quickOpen(_ panes: ProjectPaneActions?) -> some View {
        Button("Open Quickly…") { panes?.quickOpen() }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(panes?.canSearch != true)
    }

    static func reveal(_ panes: ProjectPaneActions?) -> some View {
        Button("Reveal in Project Navigator") { panes?.reveal() }
            .keyboardShortcut("j", modifiers: [.command, .shift])
            .disabled(panes?.canReveal != true)
    }
}

/// Search only the source names already indexed for the selected checkout.
/// No file is opened until the user confirms a match.
struct MacQuickOpen: View {
    let index: ProjectQuickOpen
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var results: [String] = []
    @State private var selection: String?
    @State private var completed: String?

    private func move(_ step: Int) {
        guard !results.isEmpty, completed == query else { return }
        let current = selection.flatMap { results.firstIndex(of: $0) } ?? 0
        selection = results[max(0, min(results.count - 1, current + step))]
    }

    private func choose(_ path: String?) {
        guard completed == query, let path, results.contains(path) else { return }
        open(path)
        dismiss()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Open Quickly", text: $query)
                    .accessibilityIdentifier("quick-open-query")
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { choose(selection) }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                if completed != query { ProgressView().controlSize(.small) }
            }.padding()
            Divider()
            ScrollViewReader { proxy in
                List(results, id: \.self, selection: $selection) { path in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: (path as NSString).lastPathComponent).lineLimit(1)
                            Text(verbatim: path).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    } icon: {
                        Image(systemName: path == "Package.swift" ? "shippingbox" : "swift")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .tag(path)
                    .onTapGesture(count: 2) { choose(path) }
                    .onTapGesture { selection = path }
                }
                .listStyle(.inset)
                .overlay {
                    if completed == query && results.isEmpty { ContentUnavailableView.search(text: query) }
                }
                .onChange(of: selection) { _, path in
                    if let path { proxy.scrollTo(path) }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") { choose(selection) }
                    .keyboardShortcut(.defaultAction).disabled(completed != query || selection == nil)
            }.padding(12)
        }
        .frame(width: 560, height: 420)
        .onAppear { focused = true }
        .task(id: query) {
            let search = query
            let found = await Task.detached(priority: .userInitiated) { [index] in
                index.matches(search)
            }.value
            guard !Task.isCancelled, search == query else { return }
            results = found
            selection = found.first
            completed = search
        }
    }
}
#endif
