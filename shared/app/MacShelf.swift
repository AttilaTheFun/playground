#if os(macOS) && canImport(ShakerProjectLibrary)
import AppKit
import Foundation
import Observation
import ShakerProjectLibrary
import ShakerWorkspace
import SwiftUI
import UniformTypeIdentifiers

/// The sidebar owns references, never the user's external directories.
/// Only the selected package has an active editor and agent connection.
@MainActor @Observable final class MacShelf {
    static let orbit = "/orbit"
    static let examples = "/examples"
    static let previousExamples = "/examples/previous"
    static let previousOrbit = "/orbit/previous"
    static let file = "/file"
    static func tag(_ project: ProjectLibrary.Project) -> String { "/package/" + project.id }

    private(set) var projects: [ProjectLibrary.Project] = []
    private(set) var external: URL?
    private(set) var current: ProjectLibrary.Project?
    private(set) var created = false
    /// A volume without a stable ID can still be edited during the explicit
    /// Open that granted it. Only the live directory handle can prove that.
    private(set) var chosenDirectory: PackageDirectory?
    private(set) var openID = UUID()
    var expanded: Set<String> = []
    var revealID = UUID()
    private(set) var index: [String: [ProjectTreeItem]] = [:]
    private(set) var indexError: [String: String] = [:]
    private(set) var omissions: [String: PackageInventory.Omission] = [:]
    var destination: (tag: String, path: String)?
    @ObservationIgnored private var scans: [String: UUID] = [:]
    var error: String?
    @ObservationIgnored private(set) var library: ProjectLibrary?
    @ObservationIgnored var editorID: UUID?
    @ObservationIgnored var beforeLeaving: ((WebProject?) -> Bool)?

    func proceed(_ action: () -> Void) {
        if beforeLeaving?(nil) != false { action() }
    }

    func confirmDeletion(_ project: WebProject, selected: Bool) -> Bool {
        if selected, let beforeLeaving { return beforeLeaving(project) }
        return EditorPrompt.ask([], deleting: project) == .discard
    }

    func start() {
        guard library == nil else { return }
        do {
            let db = try ProjectLibrary(path: ShakerFiles.url("ProjectLibrary.sqlite").path)
            let backups = ShakerFiles.root.deletingLastPathComponent().appendingPathComponent("Shaker Backups", isDirectory: true)
            try db.backUpLegacyCatalog(in: backups)
            projects = try db.snapshot().projects.filter { !$0.isVirtual }
            library = db
        } catch { self.error = error.localizedDescription }
    }

    func url(for id: String?, store: WebProjectStore) -> URL? {
        if id == Self.orbit { return store.orbit }
        if id == Self.previousOrbit { return store.previousOrbit }
        if id == Self.previousExamples { return store.previousExamples }
        if id == Self.examples { return store.examples }
        if id == Self.file || (current != nil && id == current.map(Self.tag)) { return external }
        return nil
    }

    private func authorized(_ project: ProjectLibrary.Project) throws -> URL {
        var granted: URL?
        if let data = project.bookmark {
            var stale = false
            granted = try URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            if stale { throw ProjectLibrary.Failure.changedFolder }
        }
        let scoped = granted?.startAccessingSecurityScopedResource() == true
        defer { if scoped { granted?.stopAccessingSecurityScopedResource() } }
        return try ProjectLibrary.checkedFolder(for: project, granted: granted)
    }

    // Expanding a closed package reads names on demand. Its contents never
    // become the agent's document until the user actually selects a file.
    func browse(_ tag: String, store: WebProjectStore) {
        let token = UUID()
        scans[tag] = token
        indexError[tag] = nil
        do {
            let project = projects.first { Self.tag($0) == tag }
            let url: URL
            if let project { url = try authorized(project) }
            else if let local = self.url(for: tag, store: store) { url = local }
            else { throw ProjectLibrary.Failure.missing }
            let db = library
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    Result { () throws -> ([ProjectTreeItem], PackageInventory.Omission?) in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let folder: SwiftPackageFolder
                        if let project, let db { folder = try db.reopen(project, granted: url, includingResources: true) }
                        else if let local = try SwiftPackageFolder(opening: url, includingResources: true) { folder = local }
                        else { throw ProjectLibrary.Failure.notPackage }
                        return (ProjectTreeItem.tree(paths: folder.paths, inventory: folder.inventory, summary: folder.summary), folder.inventory?.omission)
                    }
                }.value
                guard scans[tag] == token else { return }
                do {
                    let (tree, omission) = try result.get()
                    cache(tree, omission: omission, for: tag)
                } catch { indexError[tag] = error.localizedDescription }
            }
        } catch { indexError[tag] = error.localizedDescription }
    }

    func cache(_ tree: [ProjectTreeItem], omission: PackageInventory.Omission?, for tag: String) {
        omissions[tag] = omission
        scans[tag] = nil
        indexError[tag] = nil
        index[tag] = tree
    }

    func collapse(_ tag: String, keepIndex: Bool = false) {
        expanded.remove(tag)
        scans[tag] = nil
        if !keepIndex {
            index[tag] = nil
            omissions[tag] = nil
        }
        indexError[tag] = nil
    }

    /// Moving between files updates the row revision. Only a new Open
    /// changes the window's identity and can replace its active editor.
    func remember(tag: String, product: String, source: String, in folder: SwiftPackageFolder) {
        guard let library, let previous = current, tag == Self.tag(previous),
              let index = projects.firstIndex(where: { $0.id == previous.id }),
              folder.paths.contains(where: { $0.utf8.elementsEqual(source.utf8) }) else { return }
        let executable = folder.summary?.executables.contains(product) == true ? product : previous.executable
        let choice = product.isEmpty ? nil : product
        if previous.source == source, previous.product == choice, previous.executable == executable { return }
        do {
            let updated = try library.remember(previous, executable: executable, product: choice, source: source)
            current = updated
            projects[index] = updated
        } catch { self.error = error.localizedDescription }
    }

    /// Restore only a previously authorized folder with the same identity.
    func select(_ tag: String, apply: (String) -> Void) {
        do {
            if let project = projects.first(where: { Self.tag($0) == tag }) {
                let url = try authorized(project)
                try library?.select(project.id)
                current = project
                external = url
            } else {
                if tag.hasPrefix("/package/") { throw ProjectLibrary.Failure.missing }
                current = nil
                external = nil
            }
            chosenDirectory = nil
            created = false
            apply(tag)
        } catch { self.error = error.localizedDescription }
    }

    private(set) var savingOrbit = false

    /// An upgrade leaves the user's first copy alone. Export the bundled
    /// package into a new folder without switching the running editor.
    func saveOrbitCopy() {
        guard !savingOrbit else { return }
        guard let library else { error = ProjectLibrary.Failure.incompatibleDatabase.localizedDescription; return }
        let panel = NSSavePanel()
        panel.title = "Save Fresh Copy of Orbit"
        panel.message = "Choose a new folder name for the Orbit included with this version of Shaker. " +
            "The copy will appear in the sidebar. Your current project will stay open."
        panel.nameFieldStringValue = "Orbit Copy"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let choice = panel.url else { return }
        savingOrbit = true
        Task {
            defer { savingOrbit = false }
            let saved: URL
            do {
                saved = try await Task.detached(priority: .userInitiated) {
                    let scoped = choice.startAccessingSecurityScopedResource()
                    defer { if scoped { choice.stopAccessingSecurityScopedResource() } }
                    return try OrbitExample.saveFreshCopy(to: choice, catalog: WebProjectStore.orbitCatalog)
                }.value
            } catch {
                if (error as? CocoaError)?.code == .fileWriteFileExists || (error as? POSIXError)?.code == .EEXIST {
                    self.error = "That name is taken. Choose a new name for your copy of Orbit."
                } else if let issue = error as? ProjectError {
                    switch issue {
                    case .unsafeFile, .conflict:
                        self.error = "Choose an unused name in a writable folder and try saving Orbit again."
                    case .oversized:
                        self.error = "The bundled Orbit package exceeds the size limit for a new copy."
                    default: self.error = issue.description
                    }
                } else if error is DecodingError {
                    self.error = "Shaker couldn’t read the bundled Orbit package."
                } else {
                    self.error = "Couldn’t save a fresh copy of Orbit. " + error.localizedDescription
                }
                return
            }
            do {
                let scoped = saved.startAccessingSecurityScopedResource()
                defer { if scoped { saved.stopAccessingSecurityScopedResource() } }
                let data = try saved.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil,
                                                  relativeTo: nil)
                let project = try library.open(saved, bookmark: data, select: false)
                try library.remember(project, executable: "Orbit", product: "Orbit", source: "Orbit/Abilities/Gravity.swift")
                projects = try library.snapshot().projects.filter { !$0.isVirtual }
            } catch {
                self.error = "The package was saved at " + saved.path +
                    " but couldn’t be added to the sidebar. " + error.localizedDescription
            }
        }
    }

    private static func chooseTemplate(for directory: URL) -> AppleProjectTemplate? {
        let options = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 28), pullsDown: false)
        options.addItems(withTitles: AppleProjectTemplate.allCases.map(\.rawValue))
        options.setAccessibilityLabel("Template")
        let choices = NSAlert()
        choices.messageText = "Choose a template"
        choices.informativeText = "Create a Swift package in “" + directory.lastPathComponent + "”."
        choices.accessoryView = options
        choices.addButton(withTitle: "Create")
        choices.addButton(withTitle: "Cancel")
        guard choices.runModal() == .alertFirstButtonReturn, let name = options.titleOfSelectedItem else { return nil }
        return AppleProjectTemplate(rawValue: name)
    }

    func open(create: Bool = false, file: Bool = false, relink: ProjectLibrary.Project? = nil,
              store: WebProjectStore, apply: @escaping (String) -> Void) {
        // Menu shortcuts reach this method during a SwiftUI transaction.
        // AppKit rejects runModal() at that point, so start the panel
        // asynchronously and check the live draft once it finishes.
        let picker: NSSavePanel
        if create {
            let panel = NSSavePanel()
            panel.title = "New Project"
            panel.prompt = "Next"
            panel.message = "Choose a name and location for a new project folder."
            panel.nameFieldStringValue = "My App"
            panel.canCreateDirectories = true
            picker = panel
        } else {
            let panel = NSOpenPanel()
            panel.title = file ? "Open Swift File" : (relink == nil ? "Open" : "Choose Project Folder Again")
            panel.message = file ? "Choose a Swift source file." : "Choose a project folder containing Package.swift."
            panel.canChooseFiles = file
            panel.canChooseDirectories = !file
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = file ? [.swiftSource] : [.folder]
            picker = panel
        }
        picker.begin { [self] response in
            guard response == .OK, let url = picker.url else { return }
            // A modal template chooser starts its own event loop. Dismiss
            // the location panel first so the two panels never overlap.
            picker.orderOut(nil)
            let template = create ? Self.chooseTemplate(for: url) : nil
            guard !create || template != nil else { return }
            accept(url, template: template, relink: relink, store: store, apply: apply)
        }
    }

    private func accept(_ url: URL, template: AppleProjectTemplate?, relink: ProjectLibrary.Project?,
                        store: WebProjectStore, apply: @escaping (String) -> Void) {
        proceed { [self] in
            do {
                let folder = try template?.make(at: url) ?? url
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                let path = folder.standardizedFileURL.resolvingSymlinksInPath().path
                for tag in [Self.orbit, Self.examples, Self.previousOrbit, Self.previousExamples]
                    where path == self.url(for: tag, store: store)?.standardizedFileURL.resolvingSymlinksInPath().path {
                    if relink != nil { throw ProjectLibrary.Failure.duplicate }
                    select(tag, apply: apply)
                    return
                }
                if try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    guard let library else { throw ProjectLibrary.Failure.incompatibleDatabase }
                    guard let chosen = try PackageDirectory(opening: folder) else { throw ProjectLibrary.Failure.missing }
                    let data = try folder.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil,
                                                       relativeTo: nil)
                    let project: ProjectLibrary.Project
                    if let relink {
                        project = try library.relink(relink, to: folder, bookmark: data)
                        try library.select(project.id)
                    } else {
                        project = try library.open(folder, bookmark: data)
                    }
                    try chosen.check()
                    guard chosen.url.path.utf8.elementsEqual(project.path.utf8) else {
                        throw ProjectLibrary.Failure.changedFolder
                    }
                    projects = try library.snapshot().projects.filter { !$0.isVirtual }
                    chosenDirectory = project.directoryIdentity == nil ? chosen : nil
                    current = project
                    openID = UUID()
                    external = folder
                    created = template == .app || template == .counter
                    apply(Self.tag(project))
                } else {
                    guard folder.pathExtension == "swift" else { throw ProjectLibrary.Failure.invalidPath }
                    current = nil
                    chosenDirectory = nil
                    openID = UUID()
                    external = folder
                    created = false
                    apply(Self.file)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    func remove(_ project: ProjectLibrary.Project, done: () -> Void) {
        do {
            guard let library else { throw ProjectLibrary.Failure.missing }
            try library.remove(project)
            collapse(Self.tag(project))
            projects = try library.snapshot().projects.filter { !$0.isVirtual }
            if current?.id == project.id {
                current = nil
                external = nil
                chosenDirectory = nil
            }
            done()
        } catch { self.error = error.localizedDescription }
    }

    // A resource row is only a name. Revalidate the grant and the path on
    // demand. Finder selects the file without giving its contents to a run.
    func revealResource(_ item: ProjectTreeItem, in tag: String, store: WebProjectStore) {
        do {
            guard item.isResource else { return }
            let folder: URL
            if let project = projects.first(where: { Self.tag($0) == tag }) {
                folder = try authorized(project)
            } else if let local = url(for: tag, store: store) {
                folder = local
            } else { throw ProjectLibrary.Failure.missing }
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            guard let directory = try PackageDirectory(opening: folder) else { throw ProjectError.missing }
            reveal(try directory.location(ofResource: item))
        } catch { self.error = error.localizedDescription }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}

#endif
