#if os(iOS) && canImport(ShakerProjectLibrary)
import Foundation
import Observation
import ShakerProjectLibrary
import ShakerWorkspace
import SwiftUI
import UniformTypeIdentifiers

/// The recent list holds granted folders. Removing a reference leaves
/// the original package in Files. Built-in packages have separate entries.
@MainActor @Observable final class MobileProjectShelf {
    private(set) var projects: [ProjectLibrary.Project] = []
    private(set) var library: ProjectLibrary?
    private(set) var current: ProjectLibrary.Project?
    private(set) var chosen: PackageDirectory?
    @ObservationIgnored private var scoped: URL?
    var choosing = false
    var creating = false
    var error: String?

    func start() {
        guard library == nil else { return }
        do {
            let db = try ProjectLibrary(path: ShakerFiles.url("ProjectLibrary.sqlite").path)
            library = db
            try reload(db)
        } catch { self.error = error.localizedDescription }
    }

    private func reload(_ db: ProjectLibrary) throws {
        projects = try db.snapshot().projects.filter { !$0.isVirtual }
    }

    func remove(_ record: ProjectLibrary.Project) {
        guard let library else { return }
        do {
            try library.remove(record)
            try reload(library)
        } catch { self.error = error.localizedDescription }
    }

    func close() {
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        current = nil
        chosen = nil
    }

    func open(_ url: URL, using grant: URL? = nil, select: (URL) -> Void) throws {
        guard let library else { throw ProjectLibrary.Failure.incompatibleDatabase }
        let permission = grant ?? url
        let acquired = permission.startAccessingSecurityScopedResource()
        var accepted = false
        defer {
            if acquired && !accepted { permission.stopAccessingSecurityScopedResource() }
        }
        guard let directory = try PackageDirectory(opening: url) else { throw ProjectLibrary.Failure.missing }
        // Some document providers allow access only for this visit. An
        // explicit Open can still use that handle without trusting a path.
        let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                             relativeTo: nil)
        let project = try library.open(url, bookmark: bookmark)
        try directory.check()
        guard project.path.utf8.elementsEqual(directory.url.path.utf8) else { throw ProjectLibrary.Failure.changedFolder }
        try reload(library)
        close()
        accepted = true
        current = project
        chosen = directory
        if acquired { scoped = permission }
        select(url)
    }

    func reopen(_ record: ProjectLibrary.Project, select: (URL) -> Void) {
        do {
            guard let library, let bookmark = record.bookmark else { throw ProjectLibrary.Failure.changedFolder }
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            guard !stale else { throw ProjectLibrary.Failure.changedFolder }
            let acquired = url.startAccessingSecurityScopedResource()
            var accepted = false
            defer { if acquired && !accepted { url.stopAccessingSecurityScopedResource() } }
            _ = try ProjectLibrary.checkedFolder(for: record, granted: url)
            try library.select(record.id)
            close()
            accepted = true
            current = record
            if acquired { scoped = url }
            select(url)
        } catch {
            self.error = "Choose Open… and select the folder again. " + error.localizedDescription
        }
    }
}

struct MobileProjectMenu: View {
    @Bindable var shelf: MobileProjectShelf
    let store: WebProjectStore
    let select: (URL) -> Void

    var body: some View {
        Menu {
            Button { shelf.choosing = true } label: { Label("Open…", systemImage: "folder") }
                .accessibilityIdentifier("open-project-file")
            Button { shelf.creating = true } label: { Label("New Project…", systemImage: "plus") }
                .accessibilityIdentifier("new-project")
            if store.examples == nil || store.orbit == nil {
                Divider()
                if store.examples == nil { Button("Restore Examples") { store.restoreExamples() } }
                if store.orbit == nil { Button("Restore Orbit") { store.restoreOrbit() } }
            }
        } label: {
            Label("Projects", systemImage: "plus")
        }
        .accessibilityIdentifier("project-menu")
        .fileImporter(isPresented: $shelf.choosing, allowedContentTypes: [.folder]) { result in
            do { try shelf.open(result.get(), select: select) }
            catch { shelf.error = error.localizedDescription }
        }
        .sheet(isPresented: $shelf.creating) {
            MobileNewProject(shelf: shelf, select: select)
        }
        .alert("Cannot Open Project", isPresented: Binding(
            get: { shelf.error != nil }, set: { if !$0 { shelf.error = nil } }
        )) {
            Button("OK") { shelf.error = nil }
        } message: { Text(shelf.error ?? "") }
    }
}

private struct MobileNewProject: View {
    let shelf: MobileProjectShelf
    let select: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var destination: URL?
    @State private var name = "My App"
    @State private var template = AppleProjectTemplate.app
    @State private var picking = false
    @State private var message: String?
    @State private var writing = false

    private func create() {
        guard let parent = destination, !writing else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("."), trimmed.utf8.count <= 180,
              !trimmed.contains(where: { "/\\\":".contains($0) }),
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil else {
            message = StarterApp.Failure.invalidName.localizedDescription
            return
        }
        writing = true
        message = nil
        let target = parent.appendingPathComponent(trimmed, isDirectory: true)
        Task { @MainActor in
            let acquired = parent.startAccessingSecurityScopedResource()
            defer {
                if acquired { parent.stopAccessingSecurityScopedResource() }
                writing = false
            }
            do {
                let url = try await Task.detached(priority: .userInitiated) { [template] in
                    try template.make(at: target)
                }.value
                try shelf.open(url, using: parent) { url in
                    dismiss()
                    select(url)
                }
            } catch {
                message = (error as? ProjectError)?.description ?? error.localizedDescription
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Location") {
                    Button {
                        picking = true
                    } label: {
                        Label(destination?.lastPathComponent ?? "Choose Folder…", systemImage: "folder")
                    }
                    TextField("Name", text: $name)
                }
                Section("Template") {
                    Picker("Template", selection: $template) {
                        ForEach(AppleProjectTemplate.allCases) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .disabled(writing)
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(writing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if writing { ProgressView() }
                    else { Button("Create", action: create).disabled(name.isEmpty || destination == nil) }
                }
            }
        }
        .interactiveDismissDisabled(writing)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do { destination = try result.get(); message = nil }
            catch { message = error.localizedDescription }
        }
    }
}
#endif
