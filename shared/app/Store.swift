// Projects for the web and Android Shaker apps: files in the app's
// Application Support under shaker/ (FileManager's; the web keeps them
// in IndexedDB), one directory per project. The legacy index remains
// separate from Swift packages. What Shaker kept before 0.31 is
// moved over once, the first time the new store is empty.

import Foundation
import Observation
import SwiftUI
import Isomer
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif

struct WebProject: Identifiable, Equatable {
    var id: String
    var name: String
    #if os(WASI) || os(Android)
    var folder: BrowserFolder?
    #endif
}

struct WebTemplate: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var asset: String?
    var subtitle: String

    static let blank = WebTemplate(name: "Blank", asset: nil, subtitle: "An empty App with one screen.")
    static let all: [WebTemplate] = [blank]

    static let blankSource = """
    import SwiftUI

    @main
    struct MyApp: App {
        var body: some Scene { WindowGroup { RootView() } }
    }

    struct RootView: View {
        var body: some View {
            VStack(spacing: 12) {
                Text("Hello, Isomer").font(.title)
                Text("Edit App.swift and run your changes.").foregroundColor(.secondary)
            }
            .padding()
        }
    }
    """

    func source() -> String { Self.blankSource }
}

/// Shaker's files: Application Support/shaker/<path>.
enum ShakerFiles {
    static var root: URL {
        #if os(Windows)
        if let profile = DisposableDesktopProfile.current {
            return profile.support.appendingPathComponent("shaker", isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("shaker", isDirectory: true)
    }

    static func url(_ path: String) -> URL { root.appendingPathComponent(path, isDirectory: false) }

    static func read(_ path: String) -> String? {
        guard let data = try? Data(contentsOf: url(path)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ path: String, _ contents: String) {
        write(path, Data(contents.utf8))
    }

    static func write(_ path: String, _ data: Data) {
        let target = url(path)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target)
    }

    static func delete(_ path: String) {
        try? FileManager.default.removeItem(at: url(path))
    }

    /// The projects as the host kept them before 0.31 (`shaker/...` in
    /// its old file service), written here once: when there is no index yet.
    static func moveLegacyFiles() {
        guard !FileManager.default.fileExists(atPath: url(indexPath).path),
              let host = ShakerHost.service,
              let json = parseJSON(host.legacyFiles()), case .object(let files) = json else { return }
        for (path, value) in files {
            guard path.hasPrefix("shaker/"), let base64 = value.string,
                  let data = Data(base64Encoded: base64) else { continue }
            write(String(path.dropFirst("shaker/".count)), data)
        }
    }

    static let indexPath = "projects.json"
    #if os(WASI) || os(Android)
    static let selectionPath = "browser-selection"
    #endif
}

@Observable
final class WebProjectStore {
    private(set) var projects: [WebProject] = []
    var selection: String?
    /// The templates this install has seen (TemplateArrivals): nil until its
    /// index records them.
    private var seenTemplates: [String]?
    /// Whether the install had a legacy projects.json index at launch.
    private(set) var hasIndex = false

    #if canImport(ShakerWorkspace)
    #if os(Linux) || os(Windows)
    var localPackages = LocalPackages(root: ShakerFiles.root)
    #endif
    private(set) var examples: URL?
    private(set) var examplesError: String?

    func installExamples(restoring: Bool = false) {
        do {
            examples = try ProjectBundle.installOnce(in: ShakerFiles.root, restoring: restoring) {
                #if os(Linux) || os(Windows)
                let asset = DesktopFiles.resource("Examples.zip")
                #else
                let asset = Bundle.main.url(forResource: "Examples", withExtension: "zip")
                #endif
                guard let zip = asset else { throw CocoaError(.fileReadNoSuchFile) }
                return try Data(contentsOf: zip)
            }
            examplesError = nil
        } catch { examplesError = error.localizedDescription }
    }

    func restoreExamples() { installExamples(restoring: true) }
    #endif

    #if os(macOS) && canImport(ShakerProjectLibrary)
    private(set) var backup: URL?
    #endif
    private(set) var migrationFailed = false

    init() {
        #if os(macOS) || os(Linux) || os(Windows)
        do {
            #if os(macOS) && canImport(ShakerProjectLibrary)
            backup = try ProjectBackup.prepare(in: ShakerFiles.root.deletingLastPathComponent())
            #endif
            try ProjectMigration.copyIfNeeded(in: ShakerFiles.root.deletingLastPathComponent())
        } catch {
            migrationFailed = true
            return
        }
        #endif
        ShakerFiles.moveLegacyFiles()
        load()
        let indexedCount = projects.count
        #if canImport(ShakerWorkspace)
        #if os(Linux) || os(Windows)
        installExamples()
        localPackages.refresh()
        #elseif os(macOS) || os(iOS)
        installExamples()
        #endif
        let missing = ProjectCopies.unindexed(in: ShakerFiles.root, excluding: Set(projects.map(\.id)))
        for id in missing {
            projects.append(WebProject(id: id, name: uniqueName(for: "Recovered Project")))
        }
        #endif
        let recovered = projects.count > indexedCount
        // Never overwrite an existing project, even if its name coincides
        // with an old sample. Keep unmodified samples in the legacy index
        // so opening an older installation still finds every original.
        retired = projects.filter { project in
            Self.oldSamples[project.name].map { file in
                TemplateHistory.template(of: source(project.id)) == file &&
                    ShakerFiles.read(project.id + "/chat.json") == nil
            } == true
        }
        let archived = Set(retired.map(\.id))
        projects.removeAll { archived.contains($0.id) }
        if !projects.contains(where: { $0.id == selection }) { selection = projects.first?.id }
        if recovered { save() }
        #if os(WASI) || os(Android)
        for (folder, title) in BrowserFolder.registered(in: ShakerFiles.root, sources: .browser) {
            projects.append(WebProject(id: folder.id, name: uniqueName(for: title), folder: folder))
        }
        if let id = ShakerFiles.read(ShakerFiles.selectionPath), projects.contains(where: { $0.id == id }) {
            selection = id
        } else if !projects.contains(where: { $0.id == selection }) {
            selection = projects.first?.id
        }
        #endif
        // A requested template (the splash's "Edit this page"): select that
        // project, creating it from the template when it is not there.
        let wanted = AppInfo.requestedTemplate
        if !wanted.isEmpty {
            if let existing = projects.first(where: { $0.name == wanted }) {
                select(existing.id)
            } else if let template = WebTemplate.all.first(where: { $0.name == wanted }) {
                create(named: template.name, template: template)
            }
        }
    }

    private func load() {
        guard let text = ShakerFiles.read(ShakerFiles.indexPath), let json = parseJSON(text) else { return }
        hasIndex = true
        projects = (json["projects"].array ?? []).compactMap { entry in
            guard let id = entry["id"].string, let name = entry["name"].string else { return nil }
            return WebProject(id: id, name: name)
        }
        selection = json["selection"].string ?? projects.first?.id
        seenTemplates = json["seenTemplates"].array?.compactMap(\.string)
    }

    private var retired: [WebProject] = []
    private static let oldSamples = [
        "Counter": "Counter.swift", "Living Typography": "LivingTypography.swift", "2048": "Game2048.swift",
        "Hacker News": "HackerNews.swift", "Meme Creator": "MemeCreator.swift", "Pokédex": "Pokedex.swift",
        "Date Planner": "DatePlanner.swift", "Map Explorer": "MapExplorer.swift",
        "Floating Menu": "FloatingMenu.swift", "This website": "Splash.swift",
    ]

    private func index(_ projects: [WebProject], selection: String?) -> String {
        JSONValue.object([
            "projects": .array((projects + retired).map { .object(["id": .string($0.id), "name": .string($0.name)]) }),
            "selection": selection.map { .string($0) } ?? .null,
            "seenTemplates": seenTemplates.map { .array($0.map { .string($0) }) } ?? .null,
        ]).encoded()
    }

    private func save() {
        #if os(WASI) || os(Android)
        // The legacy index only owns standalone projects. Folder receipts
        // and the current selection have separate lifetimes across tabs.
        let projects = self.projects.filter { $0.folder == nil }
        #endif
        let contents = index(projects, selection: selection)
        #if canImport(ShakerWorkspace)
        try? Data(contents.utf8).write(to: ShakerFiles.url(ShakerFiles.indexPath), options: .atomic)
        #else
        ShakerFiles.write(ShakerFiles.indexPath, contents)
        #endif
    }

    #if os(WASI) || os(Android)
    /// Only an explicit New Project action creates a package. Preserve
    /// previously saved App.swift projects, transcripts and template links.
    @MainActor
    func newBrowserProject(named name: String, template: ProjectTemplate) async throws -> String {
        let title = uniqueName(for: name)
        let folder = try await BrowserFolder.create(named: title, template: template, in: ShakerFiles.root, sources: .browser)
        try register(folder, named: title)
        return folder.id
    }

    func register(_ folder: BrowserFolder, named name: String, select shouldSelect: Bool = true) throws {
        let previous = folder.isExamples ? projects.lastIndex { $0.folder?.isExamples == true } : nil
        let title = previous.map { projects[$0].name } ?? uniqueName(for: name)
        let project = WebProject(id: folder.id, name: title, folder: folder)
        do {
            try folder.register(named: project.name)
        } catch {
            // The starter can already contain another tab’s edits. Its
            // durable index lets Open Examples retry a missing receipt.
            if !folder.isExamples {
                ShakerFiles.delete(folder.id)
                Task { @MainActor in try? await folder.removeSources() }
            }
            throw BrowserSelection.Failure.storage
        }
        // A different tab removed this starter. Retire only the stale
        // sidebar row and keep any unsaved text reachable for Save a Copy.
        if let previous, let old = projects[previous].folder {
            if old.text != nil && !old.saved {
                old.retireExamples()
                projects[previous].name = uniqueName(for: "Examples (Removed)")
            } else {
                projects.remove(at: previous)
            }
        }
        projects.append(project)
        if shouldSelect || !projects.contains(where: { $0.id == selection }) { select(folder.id) }
    }
    #endif

    #if canImport(ShakerWorkspace)
    func saveCopy(named name: String, source: Data, select: Bool = true) throws -> WebProject {
        let title = uniqueName(for: name)
        let id = try ProjectCopies.save(source, in: ShakerFiles.root) { id in
            let next = projects + [WebProject(id: id, name: title)]
            let contents = index(next, selection: select ? id : selection)
            try Data(contents.utf8).write(to: ShakerFiles.url(ShakerFiles.indexPath), options: .atomic)
        }
        let project = WebProject(id: id, name: title)
        projects.append(project)
        if select { selection = id }
        return project
    }
    #endif

    func uniqueName(for title: String) -> String {
        let existing = Set(projects.map(\.name))
        var name = title
        var suffix = 2
        while existing.contains(name) {
            name = title + " (\(suffix))"
            suffix += 1
        }
        return name
    }

    @discardableResult
    func create(named name: String, template: WebTemplate, select: Bool = true) -> WebProject {
        let project = WebProject(id: UUID().uuidString, name: name)
        projects.append(project)
        write(project.id, source: template.source())
        if select { selection = project.id }
        save()
        return project
    }

    func delete(_ id: String) {
        #if os(WASI) || os(Android)
        let folder = projects.first(where: { $0.id == id })?.folder
        #endif
        projects.removeAll { $0.id == id }
        ShakerFiles.delete(id)
        if selection == id { selection = projects.first?.id }
        #if os(WASI) || os(Android)
        if let selection { select(selection) } else { ShakerFiles.delete(ShakerFiles.selectionPath) }
        if folder != nil { return }
        #endif
        save()
    }

    func select(_ id: String) {
        selection = id
        #if os(WASI) || os(Android)
        ShakerFiles.write(ShakerFiles.selectionPath, id)
        #else
        save()
        #endif
    }

    func source(_ id: String) -> String {
        ShakerFiles.read("\(id)/App.swift") ?? ""
    }

    func write(_ id: String, source: String) {
        ShakerFiles.write("\(id)/App.swift", source)
    }

    func loadChat(_ id: String) -> [ChatMessage] {
        guard let text = ShakerFiles.read("\(id)/chat.json"), let json = parseJSON(text) else { return [] }
        return (json.array ?? []).compactMap(ChatMessage.init(json:))
    }
}
