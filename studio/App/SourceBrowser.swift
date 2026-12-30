import Foundation
import ShakerLive
import SwiftUI

/// Project-relative paths are labels, never URLs to read from disk.
struct SwiftFiles<Content: View>: View {
    let files: [String]
    let preferred: String
    var unsaved: Set<String> = []
    @ViewBuilder let content: (String) -> Content
    @State private var selected: String?
    @State private var browsing = false
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let first = files.first {
                let fallback = files.contains(preferred) ? preferred : first
                let path = selected.flatMap { files.contains($0) ? $0 : nil } ?? fallback
                HStack {
                    if files.count > 1 {
                        Button(browsing ? "Back" : "Files (\(files.count))") {
                            query = ""
                            browsing.toggle()
                        }.accessibilityIdentifier("swift-file-list")
                    }
                    Text(verbatim: path).font(.caption).lineLimit(2)
                    if unsaved.contains(path) {
                        Text("Unsaved").font(.caption).foregroundColor(Ink.amber)
                    }
                    Spacer()
                }
                if browsing {
                    let matches = files.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
                    TextField("Filter Swift files", text: $query)
                    if matches.isEmpty { Text("No matching Swift files.").font(.caption) }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(matches, id: \.self) { file in
                                Button {
                                    selected = file
                                    browsing = false
                                } label: {
                                    HStack {
                                        Text(verbatim: file).font(.system(size: 13, design: .monospaced))
                                        Spacer()
                                        if unsaved.contains(file) {
                                            Text("Unsaved").font(.caption).foregroundColor(Ink.amber)
                                        }
                                        if file == path { Text("✓") }
                                    }.frame(minHeight: 44)
                                }
                            }
                        }
                    }
                } else {
                    content(path).id(path)
                }
            } else {
                Text("This project has no Swift files.")
            }
        }.padding(10)
    }
}

struct SwiftListing: View {
    let source: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        // A two-axis scroll view currently clips horizontal overflow on the web.
        // Wrap long lines there so both ends remain reachable at phone widths.
        #if os(WASI)
        let axes: Axis.Set = .vertical
        #else
        let axes: Axis.Set = [.horizontal, .vertical]
        #endif
        ScrollView(axes) {
            SwiftHighlighter.text(source, dark: scheme == .dark)
                .font(.system(size: 13, design: .monospaced))
                .fixedSize(horizontal: axes.contains(.horizontal), vertical: true)
                #if os(iOS) || os(macOS) || os(WASI)
                .textSelection(.enabled)
                #endif
                .padding(8)
                #if os(WASI)
                .frame(maxWidth: .infinity, alignment: .leading)
                #endif
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityIdentifier("swift-source-preview")
    }
}

extension Session {
    var swiftFiles: [String] {
        var names = Set(editor.document.swiftPaths)
        if hasProfile { names.formUnion(["Radius.swift", "Finish.swift"]) }
        return names.sorted()
    }

    var unsavedSwiftFiles: Set<String> {
        var unsaved = fileDrafts.unsaved
        if !source.utf8.elementsEqual(savedRadius.utf8) { unsaved.insert("Radius.swift") }
        if !finishSource.utf8.elementsEqual(savedFinish.utf8) { unsaved.insert("Finish.swift") }
        if !sceneBuffer.utf8.elementsEqual(savedScript.utf8) { unsaved.insert("Scene.swift") }
        return unsaved
    }

    /// The dedicated editors and preview-only hosts use the same working
    /// text. Ignore trailing editor events after replacing the project.
    func draftBinding(_ path: String) -> Binding<String> {
        let project = fileDrafts.id
        return Binding(get: {
            switch path {
            case "Radius.swift": return self.source
            case "Finish.swift": return self.finishSource
            case "Scene.swift": return self.sceneBuffer
            default: return self.fileDrafts.text(for: path, in: self.editor.document) ?? ""
            }
        }, set: { text in
            guard self.fileDrafts.id == project else { return }
            switch path {
            case "Radius.swift": self.source = text
            case "Finish.swift": self.finishSource = text
            case "Scene.swift": self.sceneBuffer = text
            default: self.fileDrafts.edit(text, at: path, in: self.editor.document)
            }
        })
    }

    @ViewBuilder func editSwift(_ text: Binding<String>, file: String) -> some View {
        if let editor = sourceEditor {
            editor(text, file)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TextEditor(text: text).font(.system(size: 13, design: .monospaced))
        }
    }
}

struct ProjectSources: View {
    let session: Session
    var body: some View {
        SwiftFiles(
            files: session.swiftFiles, preferred: session.hasScript ? "Scene.swift" : "Radius.swift",
            unsaved: session.unsavedSwiftFiles
        ) { path in
            if session.hasScript && session.canCompileScene && path == "Scene.swift" {
                ScriptPanel(session: session)
            } else if session.hasProfile && session.hasCompiler && (path == "Radius.swift" || path == "Finish.swift") {
                CodePanel(session: session, finish: path == "Finish.swift")
            } else {
                SourceVersions(session: session, path: path, text: session.draftBinding(path))
            }
        }.id(session.fileDrafts.id)
    }
}

private struct SourceVersions: View {
    let session: Session
    let path: String
    @Binding var text: String
    @State private var original = false
    @State private var editing = false

    private var source: String? {
        if let stored = session.editor.document.sources[path] { return stored }
        // An older vase may use the built-in profile without storing a file.
        guard session.hasProfile, session.editor.document.drafts?[path] == nil else { return nil }
        switch path {
        case "Radius.swift": return LiveVase.defaultSource
        case "Finish.swift": return Session.defaultFinish
        default: return nil
        }
    }
    private var hasDraft: Bool {
        guard let source else { return true }
        return !source.utf8.elementsEqual(text.utf8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editing {
                HStack {
                    Text("Save the project to keep this draft. The scene stays unchanged.").font(.caption)
                    Spacer()
                    Button("Preview") { editing = false }
                }
                session.editSwift($text, file: path)
            } else {
                HStack {
                    Text(original || !hasDraft ? "Source preview" : "Draft preview").font(.caption)
                    Spacer()
                    if hasDraft && source != nil {
                        Button(original ? "Show Draft" : "Show Source") { original.toggle() }
                    }
                    if !original {
                        Button("Edit Draft") { editing = true }
                    }
                }
                SwiftListing(source: original ? source ?? "" : text)
            }
        }
    }
}
