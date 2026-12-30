#if canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace
import SwiftUI
#if os(iOS) || os(macOS)
import UniformTypeIdentifiers
#endif

/// Only the editor owns access to the checkout. A run gets the text and
/// its own storage identity, never the selected path or a Git credential.
struct ProjectFileSheet: View {
    let store: WebProjectStore
    let select: (String) -> Void
    let invalidateBuilds: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectFile?
    @State private var path = ""
    @State private var scoped: URL?
    @State private var picking = false
    @State private var repository: String?
    @State private var text = ""
    @State private var status = ""
    @State private var conflict = false
    @State private var saveError: String?
    @State private var copyError: String?
    @State private var discard = false
    @State private var diagnostics: String?
    @State private var compiling = false
    @State private var running = false
    @State private var runID = UUID().uuidString

    private var dirty: Bool {
        guard let project else { return false }
        return !text.utf8.elementsEqual(project.original)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if let file = project {
                    if let repository {
                        Label("Git · " + repository, systemImage: "folder")
                            .font(.caption)
                    }
                    Text(file.file.path).font(.caption).lineLimit(2)
                    if !status.isEmpty { Text(status).font(.footnote) }
                    if let saveError, dirty && !conflict { Text(saveError).font(.footnote) }
                    if dirty && (conflict || saveError != nil) {
                        Button("Keep My Edits as a Local Project") { keepCopy() }
                        if let copyError { Text(copyError).font(.footnote) }
                    }
                    CodeEditorView(text: $text, fileName: file.file.lastPathComponent)
                        .disabled(compiling)
                    HStack {
                        if compiling {
                            ProgressView()
                            Text("Building…")
                        } else {
                            Text(dirty ? "Unsaved edits" : "Saved").font(.footnote)
                            Spacer()
                            Button("Run") { run() }
                                .accessibilityIdentifier("run-project-file")
                            Button("Save") { save() }
                                .disabled(!dirty || conflict)
                                .accessibilityIdentifier("save-project-file")
                        }
                    }
                } else {
                    picker
                    if !status.isEmpty { Text(status) }
                    Spacer()
                }
            }
            .padding()
            .navigationTitle(project?.file.lastPathComponent ?? "Open Swift Project")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if dirty { discard = true } else { dismiss() }
                    }.disabled(compiling)
                }
            }
            .confirmationDialog("Discard your edits?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
        .windowSheetFrame(minWidth: 720, minHeight: 560)
        .interactiveDismissDisabled(dirty || compiling)
        .sheet(isPresented: Binding(get: { diagnostics != nil }, set: { if !$0 { diagnostics = nil } })) {
            BuildDiagnosticsSheet(diagnostics: diagnostics ?? "")
        }
        .runCover(isPresented: $running)
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if !compiling && !running { await refresh() }
            }
        }
        #if os(iOS) || os(macOS)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.swiftSource, .folder]) { result in
            do { open(try result.get()) } catch { status = error.localizedDescription }
        }
        .onDisappear {
            if !running { releaseScope() }
        }
        #endif
    }

    @ViewBuilder private var picker: some View {
        Text("Open a Swift file or a folder containing Main.swift. Saving writes directly to that file.")
        #if os(iOS) || os(macOS)
        Button("Choose File or Folder…") { picking = true }
        #else
        TextField("Full path to a Swift file or folder", text: $path).plainTextEntry()
        Button("Open") { open(URL(fileURLWithPath: path)) }.disabled(!path.hasPrefix("/"))
        #endif
    }

    private func releaseScope() {
        #if os(iOS) || os(macOS)
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        #endif
    }

    private func open(_ url: URL) {
        #if os(iOS) || os(macOS)
        if url.startAccessingSecurityScopedResource() { scoped = url }
        #endif
        do {
            let file = try ProjectFile(opening: url)
            guard file.isSwift else {
                status = "Select the Swift source file. Open .shaker documents in 3D Studio."
                releaseScope()
                return
            }
            repository = file.repository?.lastPathComponent
            project = file
            text = String(decoding: file.original, as: UTF8.self)
            status = ""
        } catch {
            releaseScope()
            status = String(describing: error)
        }
    }

    private func refresh() async {
        guard let opened = project else { return }
        // The checkout may live on a slow volume. Read outside the UI
        // thread, then compare to the latest draft, including keystrokes
        // that arrived during the read. Ignore results overtaken by Save.
        let read = await Task.detached(priority: .utility) {
            Result {
                var latest = opened
                try latest.refresh()
                return latest
            }
        }.value
        guard !Task.isCancelled, project?.original == opened.original else { return }
        do {
            let file = try read.get()
            if file.original != opened.original {
                guard !dirty || text.utf8.elementsEqual(file.original) else { throw ProjectError.conflict }
                project = file
                text = String(decoding: file.original, as: UTF8.self)
                status = "Updated from disk."
                saveError = nil
                copyError = nil
            } else if conflict { status = "" }
            conflict = false
        } catch {
            conflict = true
            status = "Your text is still here. " + String(describing: error)
        }
    }

    private func save() {
        guard var file = project, dirty else { return }
        file.draft = Data(text.utf8)
        do {
            try file.save()
            project = file
            status = ""
            saveError = nil
            copyError = nil
            conflict = false
        } catch ProjectError.conflict {
            conflict = true
            status = ProjectError.conflict.description
        } catch ProjectError.busy {
            saveError = ProjectError.busy.description
        } catch {
            // A clean disk refresh must not hide a failed write. Keep the
            // local copy action available and allow an explicit retry.
            #if os(iOS) || os(macOS)
            let reason = (error as? ProjectError)?.description ?? error.localizedDescription
            saveError = reason + " If you selected just the file, keep a local copy of your edits, then open the containing folder instead."
            #else
            saveError = String(describing: error)
            #endif
        }
    }

    private func keepCopy() {
        guard let project else { return }
        let title = project.file.deletingPathExtension().lastPathComponent + " (local edits)"
        do {
            let local = try store.saveCopy(named: title, source: Data(text.utf8))
            select(local.id)
        } catch {
            copyError = "Couldn’t save the local project. Your edits are still here. Check storage and try again."
            return
        }
        dismiss()
    }

    private func run() {
        guard !compiling, let host = ShakerHost.service else { return }
        compiling = true
        let source = text
        invalidateBuilds()
        Task { @MainActor in
            defer { compiling = false }
            do {
                let errors = try await host.compile(source: source)
                guard errors.isEmpty else { diagnostics = errors; return }
                _ = try await host.run(project: runID)
                if let present = ShakerSurfaces.presentRun { present() }
                else { running = true }
            } catch { diagnostics = String(describing: error) }
        }
    }
}
#endif
