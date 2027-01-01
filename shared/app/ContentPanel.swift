#if canImport(ShakerEditor) && canImport(ShakerMedia)
import SwiftUI

extension View {
    /// Some desktop fonts lack the symbol glyphs used by the creative
    /// tools. Keep actions like Undo and Redo distinct by showing titles.
    @ViewBuilder func editorLabelStyle() -> some View {
        #if os(Linux) || os(Windows)
        labelStyle(.titleOnly)
        #else
        self
        #endif
    }
}
#endif

#if canImport(ShakerEditor) && canImport(ShakerWorkspace) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerEditorDescription
import ShakerWorkspace

struct SourceBuffer {
    let name: String
    var text: String
}

/// Source is one of the package’s registered representations. It goes
/// through the same public binding interface as Studio and the media tools.
struct SwiftSourceEditor: Editor {
    let editing: EditorBinding<SourceBuffer>
    var body: some View {
        CodeEditorView(text: editing.text, fileName: editing.wrappedValue.name)
    }
}

struct ContentNavigationMode: View {
    @Binding var value: EditorConfiguration.Navigator
    var body: some View {
        Picker("Navigator", selection: $value) {
            Text("Content").tag(EditorConfiguration.Navigator.content)
            Text("Files").tag(EditorConfiguration.Navigator.files)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("navigator-representation")
        .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

/// A model has one row, regardless of how many editors accept it.
struct CreativeSelection: View {
    let session: CreativeSession
    let documents: [ProjectContent.Document]
    let open: (ProjectContent.Item) -> Void

    var body: some View {
        ForEach(documents) { document in
            let entry = document.primary
            HStack(spacing: 4) {
                Button { open(entry) } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(verbatim: entry.name).lineLimit(1)
                                if entry.isFrozen { Image(systemName: "lock.fill").accessibilityLabel("Frozen") }
                            }
                            Text(verbatim: entry.editor).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } icon: { Image(systemName: entry.symbol) }
                    .editorLabelStyle()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("content-" + entry.id)
                if document.representations.count > 1 || session.showsSource {
                    CreativeMenu(session: session, document: document, open: open)
                }
            }
            .contextMenu {
                CreativeOptions(session: session, path: entry.path, open: open, document: document)
            }
        }
    }
}

private struct CreativeMenu: View {
    let session: CreativeSession
    let document: ProjectContent.Document
    let open: (ProjectContent.Item) -> Void

    var body: some View {
        Menu {
            CreativeOptions(session: session, path: document.primary.path, open: open, document: document)
        } label: {
            Label("Open With", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(.secondary)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open With")
        .accessibilityLabel("Open \(document.primary.name) With")
    }
}

struct CreativeOptions: View {
    let session: CreativeSession
    let path: String
    let open: (ProjectContent.Item) -> Void
    var document: ProjectContent.Document? = nil

    var body: some View {
        let entries = document?.representations ?? session.content?.items(in: path) ?? []
        let qualify = Set(entries.map(\.documentID)).count > 1
        ForEach(entries) { item in
            Button { open(item) } label: {
                Label(qualify ? item.name + " · " + item.editor : item.editor, systemImage: item.symbol)
            }
        }
        if session.showsSource {
            Divider()
            Button { session.showSource(path) } label: { Label("Swift Source", systemImage: "swift") }
        }
    }
}

struct CreativeDocuments: View {
    let session: CreativeSession
    let query: String
    let open: (ProjectContent.Item) -> Void

    var body: some View {
        if let content = session.content {
            if let message = content.problem {
                Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
            }
            let documents = content.gallery.filter { document in
                query.isEmpty || document.primary.name.localizedCaseInsensitiveContains(query)
                    || document.primary.path.localizedCaseInsensitiveContains(query)
                    || document.representations.contains { $0.editor.localizedCaseInsensitiveContains(query) }
            }
            if !documents.isEmpty || session.canCreateMedia {
                Section("Content") {
                    CreativeSelection(session: session, documents: documents, open: open)
                    if session.canCreateMedia {
                        Button { session.newMedia?() } label: {
                            Label("New Media…", systemImage: "plus.circle").editorLabelStyle()
                        }
                        .accessibilityIdentifier("new-media")
                    }
                }
            }
        } else if let message = session.message {
            Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
        } else { ProgressView("Reading content…").controlSize(.small) }
    }
}

struct CreativeWelcome: View {
    private var newMedia: some View {
        Button { session.newMedia?() } label: {
            Label("New Media…", systemImage: "plus").editorLabelStyle()
        }
        .accessibilityIdentifier("gallery-new-media")
    }

    let session: CreativeSession
    let open: (ProjectContent.Item) -> Void

    var body: some View {
        if let content = session.content {
            if content.gallery.isEmpty {
                VStack(spacing: 16) {
                    if session.canCreateMedia {
                        Text("Create your first image or sound.").font(.headline)
                        newMedia
                    } else {
                        ContentUnavailableView("No Editable Content", systemImage: "square.and.pencil",
                            description: Text("Use Files to review Editor.swift or add a registered editor."))
                    }
                }
            } else {
                ScrollView {
                    HStack {
                        Text("Documents").font(.title.bold())
                        Spacer()
                        if session.canCreateMedia { newMedia }
                    }
                    .padding(.horizontal, 22).padding(.top, 18)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 195), spacing: 18)], spacing: 18) {
                        ForEach(content.gallery) { document in
                            let entry = document.primary
                            Button { open(entry) } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    if let package = session.package {
                                        ContentThumbnail(document: document, content: content, package: package,
                                                         revision: content.projectionRevision(for: document),
                                                         previews: session.previews)
                                    }
                                    HStack(spacing: 10) {
                                        Image(systemName: entry.symbol).font(.title3).foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: entry.name).font(.headline).lineLimit(1)
                                            HStack(spacing: 4) {
                                                Text(verbatim: entry.editor)
                                                if entry.isFrozen {
                                                    Image(systemName: "lock.fill").accessibilityLabel("Frozen")
                                                }
                                            }
                                            .font(.callout).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.leading, 12)
                                    .padding(.trailing, 42)
                                    .frame(minHeight: 60)
                                }
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("open-document-" + entry.id)
                            .overlay(alignment: .bottomTrailing) {
                                if document.representations.count > 1 || session.showsSource {
                                    CreativeMenu(session: session, document: document, open: open)
                                        .frame(width: 42, height: 60)
                                }
                            }
                            .contextMenu {
                                CreativeOptions(session: session, path: entry.path, open: open, document: document)
                            }
                        }
                    }
                    .padding(22)
                }
            }
        } else if let error = session.message {
            ContentUnavailableView("Couldn’t Read the Project", systemImage: "folder.badge.questionmark",
                                   description: Text(error))
        } else { ProgressView("Reading project…") }
    }
}
#endif
