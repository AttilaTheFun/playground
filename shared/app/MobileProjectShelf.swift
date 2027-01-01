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
    enum Destination {
        case projects
        case package(URL, using: URL? = nil)
        case recent(ProjectLibrary.Project)
        case saved(String)
        case create(String, WebTemplate)
    }

    struct Request: Identifiable {
        let id = UUID()
        let destination: Destination
    }

    // Only a request. Keep the current security scope and database selection
    // until the visible editor has authorized this specific change.
    var request: Request?
    private(set) var projects: [ProjectLibrary.Project] = []
    private(set) var library: ProjectLibrary?
    private(set) var current: ProjectLibrary.Project?
    private(set) var chosen: PackageDirectory?
    @ObservationIgnored private var scoped: URL?
    var choosing = false
    var creating = false
    var error: String?

    func start(_ store: WebProjectStore) {
        guard library == nil else { return }
        do {
            let db = try ProjectLibrary(path: ShakerFiles.url("ProjectLibrary.sqlite").path)
            library = db
            do { try ProjectRegistration.registerOnce(store.examples, in: db) }
            catch { self.error = error.localizedDescription }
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
        let project = try library.open(url, name: ProjectRegistration.title(url), bookmark: bookmark)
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
            // A stale bookmark can resolve to exactly the original directory.
            // Require the canonical path, volume, inode and creation time
            // to match before using the grant, whether stale or fresh.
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
    let select: (MobileProjectShelf.Destination) -> Void

    var body: some View {
        Menu {
            Button { shelf.choosing = true } label: { Label("Open…", systemImage: "folder") }
                .accessibilityIdentifier("open-project-file")
            Button { shelf.creating = true } label: { Label("New Project…", systemImage: "plus") }
                .accessibilityIdentifier("new-project")
            Divider()
            Button("Open Examples") {
                store.restoreExamples()
                if let folder = store.examples { select(.package(folder)) }
                else { shelf.error = store.examplesError }
            }
        } label: {
            Label("Projects", systemImage: "plus")
        }
        .accessibilityIdentifier("project-menu")
        .fileImporter(isPresented: $shelf.choosing, allowedContentTypes: [.folder, .shakerPackage]) { result in
            do { select(.package(try result.get())) }
            catch { shelf.error = error.localizedDescription }
        }
        .sheet(isPresented: $shelf.creating) {
            MobileNewProject(select: select)
        }
    }
}

private struct MobileNewProject: View {
    let select: (MobileProjectShelf.Destination) -> Void
    @Environment(\.dismiss) private var dismiss
    // Start with the user's Shaker folder in Files. Choosing a different
    // destination keeps its security scope only for creation and this visit.
    private static let documents = FileManager.default.urls(for: .documentDirectory,
                                                            in: .userDomainMask).first
    @State private var destination: URL? = Self.documents
    @State private var name = "My App.shaker"
    @State private var template = ProjectTemplate.app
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
                    try template.create(at: target)
                }.value
                dismiss()
                select(.package(url, using: parent))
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
                        Label(destination != nil && destination == Self.documents
                              ? "Shaker on This Device" : destination?.lastPathComponent ?? "Choose Folder…",
                              systemImage: "folder")
                    }
                    .accessibilityIdentifier("create-location")
                    TextField("Name", text: $name)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("create-package-name")
                }
                Section("Template") {
                    Picker("Template", selection: $template) {
                        ForEach(ProjectTemplate.allCases, id: \.self) { choice in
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
                    else {
                        Button("Create", action: create)
                            .accessibilityIdentifier("create-package")
                            .disabled(name.isEmpty || destination == nil)
                    }
                }
            }
        }
        .interactiveDismissDisabled(writing)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do {
                let chosen = try result.get()
                destination = chosen
                message = nil
            } catch { message = error.localizedDescription }
        }
    }
}
#endif
