#if os(macOS) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI

/// A separate source viewer keeps remote text out of project drafts, autosave and builds.
@MainActor struct DependencyBrowserView: View {
    let pin: DependencyBrowser.Pin
    private let browser = DependencyBrowser()
    @Environment(\.dismiss) private var dismiss
    @State private var index: DependencyBrowser.Index?
    @State private var filter = ""
    @State private var selected: ProjectTreeItem?
    @State private var cursor: String?
    @FocusState private var listFocused: Bool
    @State private var source: String?
    @State private var issue: String?
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(pin.repository, systemImage: "shippingbox").font(.headline)
                Text(pin.version).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if let index {
                Text("Read-only · \(index.commit.prefix(12))").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    files(index).frame(minWidth: 200, idealWidth: 250, maxWidth: 320)
                    Divider()
                    reader(index)
                }
            } else {
                Text("Download the Swift file list from public GitHub. Each file loads when you open it. Nothing is added to your project.")
                if request == nil {
                    Button("Download File List") { fetch() }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("download-dependency-list")
                } else {
                    ProgressView("Loading files…")
                }
            }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(minWidth: 620, idealWidth: 920, minHeight: 380, idealHeight: 640)
        .onDisappear { request?.cancel() }
    }

    /// A native outline retains keyboard disclosure. Search shows the full
    /// paths directly. Moving the selection alone never starts a download.
    private func files(_ index: DependencyBrowser.Index) -> some View {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? nil : index.matchingSources(query)
        return VStack {
            TextField("Filter Swift files", text: $filter)
                .accessibilityIdentifier("filter-dependency-files")
                .onSubmit {
                    cursor = matches?.first?.id ?? (matches == nil ? index.items.first?.id : nil)
                    listFocused = true
                }
            List(selection: $cursor) {
                if let matches {
                    if matches.isEmpty { Text("No matching Swift files").selectionDisabled() }
                    ForEach(matches) { item in
                        file(item, in: index, showPath: true).tag(item.id)
                    }
                } else {
                    OutlineGroup(index.items, children: \.children) { item in
                        if item.children != nil {
                            Label(item.name, systemImage: "folder").tag(item.id)
                        } else {
                            file(item, in: index, showPath: false).tag(item.id)
                        }
                    }
                }
            }
            .focused($listFocused)
            .accessibilityLabel("Dependency files")
            .onKeyPress(.return) {
                guard let cursor, let item = (matches ?? index.matchingSources("")).first(where: { $0.id == cursor })
                else { return .ignored }
                open(item, in: index)
                return .handled
            }
        }
    }

    private func file(_ item: ProjectTreeItem, in index: DependencyBrowser.Index, showPath: Bool) -> some View {
        let path = index.path(for: item) ?? item.name
        return Button { open(item, in: index) } label: {
            Label(showPath ? path : item.name, systemImage: "swift")
                .lineLimit(1).truncationMode(.middle)
                .fontWeight(selected == item ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path)
        .accessibilityLabel(path)
        .accessibilityIdentifier("dependency-file-" + path)
    }

    private func reader(_ index: DependencyBrowser.Index) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selected, let path = index.path(for: selected) {
                Text(verbatim: path).font(.caption).lineLimit(1).truncationMode(.middle)
                if let source {
                    ScrollView([.vertical, .horizontal]) {
                        Text(verbatim: source)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .id(selected.id)
                } else if request != nil {
                    ProgressView("Loading source…")
                }
            } else {
                Text("Choose a Swift file to view its source.").foregroundStyle(.secondary)
            }
        }
        .padding(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func fetch() {
        start { try await browser.fetch(pin) } apply: { index = $0 }
    }

    private func open(_ item: ProjectTreeItem, in index: DependencyBrowser.Index) {
        cursor = item.id
        selected = item
        source = nil
        start { try await browser.source(for: item, in: index) } apply: { source = $0 }
    }

    private func start<Value: Sendable>(
        _ load: @escaping @MainActor () async throws -> Value, apply: @escaping @MainActor (Value) -> Void
    ) {
        request?.cancel()
        issue = nil
        request = Task {
            do {
                let result = try await load()
                guard !Task.isCancelled else { return }
                apply(result)
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
            request = nil
        }
    }
}
#endif
