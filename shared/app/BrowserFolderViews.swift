#if os(WASI)
import Foundation
import SwiftUI

struct BrowserProjectMenu: View {
    let create: () -> Void
    let opened: (BrowserFolder, String) throws -> Void
    @State private var importing = false
    @State private var failure: String?

    var body: some View {
        Menu {
            Button("Open…", systemImage: "folder") { choose() }
            Button("New Project…", systemImage: "doc.badge.plus", action: create)
        } label: {
            Label("Project Options", systemImage: "plus")
        }
        .accessibilityIdentifier("project-options")
        .help("Open a folder of Swift files in this browser or create a project")
        .disabled(importing)
        .alert("Couldn’t open the folder", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK") { failure = nil } } message: {
            Text(failure ?? "")
        }
    }

    private func choose() {
        guard !importing else { return }
        // Start synchronously while the browser counts this gesture.
        guard let picker = BrowserProjectHost.service, picker.choose() else {
            failure = "This browser couldn’t open a folder picker. Try Open again in a browser that supports folder selection."
            return
        }
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                if let (folder, name) = try await BrowserProjectHost.collect(picker) {
                    try opened(folder, name)
                }
            } catch {
                failure = (error as? BrowserSelection.Failure)?.errorDescription
                    ?? "Check access to the selected Swift files and storage for this site, then try again."
            }
        }
    }
}

struct BrowserFolderRow: View {
    let folder: BrowserFolder
    let name: String
    let selected: Bool
    let show: () -> Void
    let delete: () -> Void
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            OutlineGroup(folder.items, children: \.children) { item in
                if let slot = item.slot {
                    Button {
                        if folder.select(slot) { show() }
                    } label: {
                        Label(item.name, systemImage: item.name == "Package.swift" ? "shippingbox" : "doc")
                            .foregroundColor(selected && folder.selected == slot ? .accentColor : .primary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .help(item.id)
                    .accessibilityIdentifier("swift-file-" + item.id)
                } else {
                    Label(item.name, systemImage: "folder").lineLimit(1)
                }
            }
            if folder.items.isEmpty { Text(folder.error ?? "").font(.footnote) }
        } label: {
            Label(name, systemImage: "folder").lineLimit(1)
        }
        .contextMenu { Button("Delete Browser Copy", role: .destructive, action: delete) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", role: .destructive, action: delete)
        }
        .onAppear { if selected { expanded = true } }
        .onChange(of: selected) { value in if value { expanded = true } }
    }
}

struct BrowserFolderPage: View {
    let folder: BrowserFolder
    let active: () -> Bool
    @State private var request: UUID?
    @State private var running = false
    @State private var diagnostics: String?

    var body: some View {
        let slot = folder.selected
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: folder.path).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if request != nil {
                    ProgressView()
                } else if let application = folder.application {
                    Button("Run File", systemImage: "play.fill") { run(application, slot: slot) }
                        .help("Run only this SwiftUI app file")
                        .accessibilityIdentifier("run-file")
                }
            }
            if folder.text != nil {
                CodeEditorView(text: Binding(
                    get: { folder.text ?? "" },
                    set: { if active() { folder.edit($0, slot: slot) } }
                ), fileName: folder.path)
                .id(slot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error = folder.error {
                HStack {
                    Text(error).font(.footnote)
                    if !folder.items.isEmpty { Button("Retry") { folder.select(slot) } }
                }
            } else {
                Text("Browser copy · Edits stay in this browser. The original folder is unchanged.")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .padding()
        .onAppear { if folder.text == nil { folder.select(slot) } }
        .onDisappear { request = nil }
        .onChange(of: slot) { _ in request = nil }
        .browserBuildError($diagnostics) {
            if let application = folder.application { run(application, slot: folder.selected) }
        }
        .runCover(isPresented: $running)
    }

    private func run(_ source: String, slot: Int) {
        guard request == nil, active() else { return }
        let id = UUID()
        request = id
        Task { @MainActor in
            defer { if request == id { request = nil } }
            do {
                _ = try await ProjectBuilds.shared.run(project: folder.id, source: source) {
                    request == id && active() && folder.selected == slot
                        && folder.application?.utf8.elementsEqual(source.utf8) == true
                }
                if request == id, active() { running = true }
            } catch {
                if request == id, active() { diagnostics = String(describing: error) }
            }
        }
    }
}
#endif
