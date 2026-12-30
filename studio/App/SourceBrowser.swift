import Foundation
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
        var unsaved = Set<String>()
        if hasProfile && source != savedRadius { unsaved.insert("Radius.swift") }
        if hasProfile && finishSource != savedFinish { unsaved.insert("Finish.swift") }
        if hasScript && sceneBuffer != savedScript { unsaved.insert("Scene.swift") }
        return unsaved
    }

    @ViewBuilder func editSwift(_ text: Binding<String>, file: String) -> some View {
        if let editor = sourceEditor {
            editor(text, file)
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
            if session.hasScript && path == "Scene.swift" {
                ScriptPanel(session: session)
            } else if session.hasProfile && (path == "Radius.swift" || path == "Finish.swift") {
                CodePanel(session: session, finish: path == "Finish.swift")
            } else {
                SourceVersions(source: session.editor.document.sources[path], draft: session.editor.document.drafts?[path])
            }
        }
    }
}

private struct SourceVersions: View {
    let source: String?
    let draft: String?
    @State private var original = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(original || draft == nil ? "Source preview" : "Draft preview").font(.caption)
                Spacer()
                if draft != nil && source != nil {
                    Button(original ? "Show Draft" : "Show Source") { original.toggle() }
                }
            }
            SwiftListing(source: original ? source ?? "" : draft ?? source ?? "")
        }
    }
}
