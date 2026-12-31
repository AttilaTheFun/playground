// Projects for the web and Android Shaker apps: files in the app's
// Application Support under shaker/ (FileManager's; the web keeps them
// in IndexedDB), one directory per project. Templates are the same sample
// apps the iOS Shaker seeds, compiled in (TemplateSources, generated
// from them). What Shaker kept before 0.31 in its host's storage is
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
    #if os(WASI)
    var folder: BrowserFolder?
    #endif
}

struct WebTemplate: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var asset: String?
    var subtitle: String

    static let blank = WebTemplate(name: "Blank", asset: nil, subtitle: "An empty App with one screen.")
    static let all: [WebTemplate] = [
        blank,
        WebTemplate(name: "Counter", asset: "Counter.swift", subtitle: "One button, one number."),
        WebTemplate(name: "Living Typography", asset: "LivingTypography.swift", subtitle: "Edit a page of type and drag a glass orb through it."),
        WebTemplate(name: "2048", asset: "Game2048.swift", subtitle: "Swipe tiles; interactive drag."),
        WebTemplate(name: "Hacker News", asset: "HackerNews.swift", subtitle: "Top stories over the network service."),
        WebTemplate(name: "Meme Creator", asset: "MemeCreator.swift", subtitle: "Captions over a picked image."),
        WebTemplate(name: "Pokédex", asset: "Pokedex.swift", subtitle: "A list with remote artwork."),
        WebTemplate(name: "Date Planner", asset: "DatePlanner.swift", subtitle: "Events by day; a sheet to add one."),
        WebTemplate(name: "Map Explorer", asset: "MapExplorer.swift", subtitle: "A map with markers, a park and a route."),
        WebTemplate(name: "Floating Menu", asset: "FloatingMenu.swift", subtitle: "Slash commands floating above a box."),
        WebTemplate(name: "This website", asset: "Splash.swift", subtitle: "The front page you came from — edit it and Run."),
    ]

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

    func source() -> String {
        guard let asset, let source = TemplateSources.byName[asset] else { return Self.blankSource }
        return source
    }
}

/// Shaker's files: Application Support/shaker/<path>.
enum ShakerFiles {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
    #if os(WASI)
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
    /// Whether the install had an index (projects.json) at launch: none is a
    /// fresh install, seeded with every template.
    private(set) var hasIndex = false

    #if canImport(ShakerWorkspace)
    private(set) var examples: URL?
    private(set) var previousExamples: URL?
    private(set) var examplesError: String?

    func restoreExamples() {
        do {
            examples = try ExampleLibrary.restore(in: ShakerFiles.root) { StarterPackage.files }
            previousExamples = try ExampleLibrary.previous(in: ShakerFiles.root)
            examplesError = nil
        } catch { examplesError = error.localizedDescription }
    }

    func deleteExamples() {
        do {
            try ExampleLibrary.delete(in: ShakerFiles.root)
            examples = nil
            previousExamples = nil
            examplesError = nil
        } catch { examplesError = error.localizedDescription }
    }

    #if os(macOS) || os(iOS)
    private var orbitExample: OrbitExample = .missing
    private(set) var orbitIdentity: String?
    private(set) var previousOrbit: URL?
    private(set) var orbitError: String?
    var orbit: URL? { orbitExample.url }
    var orbitRemoved: Bool { orbitExample == .removed }

    // Remember the installed directory when we identify it. A later folder
    // at the same path must not inherit its Continue slot.
    private func setOrbit(_ example: OrbitExample) {
        orbitExample = example
        orbitIdentity = example.url.flatMap { try? PackageDirectory(opening: $0)?.identity }
    }

    nonisolated static func orbitCatalog() throws -> Data {
        guard let catalog = Bundle.main.url(forResource: "OrbitProject", withExtension: "json")
        else { throw CocoaError(.fileReadNoSuchFile) }
        return try Data(contentsOf: catalog)
    }

    func removeOrbit() {
        do {
            setOrbit(try OrbitExample.setRemoved(true, in: ShakerFiles.root))
            previousOrbit = nil
            orbitError = nil
        } catch { orbitError = error.localizedDescription }
    }

    func restoreOrbit() {
        do {
            setOrbit(try OrbitExample.restore(in: ShakerFiles.root, catalog: Self.orbitCatalog))
            previousOrbit = try OrbitExample.previous(in: ShakerFiles.root)
            orbitError = nil
        } catch { orbitError = error.localizedDescription }
    }
    #endif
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
        refreshShippedTemplates()
        #if canImport(ShakerWorkspace)
        #if os(macOS)
        let shouldInstall = (UserDefaults.standard.object(forKey: "dev.isomer.shaker.showExamples") as? Bool) != false
        #else
        let shouldInstall = true
        #endif
        if shouldInstall {
            do {
                examples = try ExampleLibrary.install(in: ShakerFiles.root) { StarterPackage.files }
                previousExamples = try ExampleLibrary.previous(in: ShakerFiles.root)
            } catch { examplesError = error.localizedDescription }
        }
        #if os(macOS) || os(iOS)
        do {
            setOrbit(try OrbitExample.install(in: ShakerFiles.root, catalog: Self.orbitCatalog))
            previousOrbit = try OrbitExample.previous(in: ShakerFiles.root)
        } catch { orbitError = error.localizedDescription }
        #endif
        let missing = ProjectCopies.unindexed(in: ShakerFiles.root, excluding: Set(projects.map(\.id)))
        let recovered = !missing.isEmpty
        for id in missing {
            projects.append(WebProject(id: id, name: uniqueName(for: "Recovered Project")))
        }
        // A damaged index does not make an existing library a fresh install.
        // Repeated launch attempts must not seed another set of samples.
        if !hasIndex && recovered {
            hasIndex = true
            seenTemplates = WebTemplate.all.filter { $0.asset != nil }.map(\.name)
        }
        #else
        let recovered = false
        #endif
        // Out of the box, one project per bundled sample; after that, the
        // templates shipped since the install last looked, after its own
        // projects. One deleted stays deleted, every one included.
        let templates = WebTemplate.all.filter { $0.asset != nil }
        let (add, seen) = TemplateArrivals.atLaunch(
            hasIndex: hasIndex, available: templates.map(\.name), seen: seenTemplates,
            projectNames: Set(projects.map(\.name)))
        for name in add {
            if let template = templates.first(where: { $0.name == name }) {
                create(named: template.name, template: template, select: false)
            }
        }
        if selection == nil { selection = projects.first?.id }
        if seen != seenTemplates || !hasIndex || recovered {
            seenTemplates = seen
            save()
        }
        #if os(WASI)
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

    /// A project whose App.swift is still a version of a template the
    /// Shaker shipped (TemplateHistory: never edited) takes the template
    /// as it is now; one with any edit keeps its source.
    private func refreshShippedTemplates() {
        for project in projects {
            let source = self.source(project.id)
            guard let asset = TemplateHistory.template(of: source),
                  let current = TemplateSources.byName[asset], current != source else { continue }
            write(project.id, source: current)
        }
    }

    private func index(_ projects: [WebProject], selection: String?) -> String {
        JSONValue.object([
            "projects": .array(projects.map { .object(["id": .string($0.id), "name": .string($0.name)]) }),
            "selection": selection.map { .string($0) } ?? .null,
            "seenTemplates": seenTemplates.map { .array($0.map { .string($0) }) } ?? .null,
        ]).encoded()
    }

    private func save() {
        #if os(WASI)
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

    #if os(WASI)
    /// Only an explicit New Project action creates a package. Preserve
    /// previously saved App.swift projects, transcripts and template links.
    @MainActor
    func newBrowserProject(named name: String, template: WebTemplate) async throws -> String {
        let title = uniqueName(for: name)
        var source = template.source()
        if template.asset == nil { source += "\n\n#Preview { RootView() }\n" }
        let folder = try await BrowserFolder.create(named: title, source: source, in: ShakerFiles.root, sources: .browser)
        try register(folder, named: title)
        return folder.id
    }

    func register(_ folder: BrowserFolder, named name: String) throws {
        let previous = folder.isOrbitStarter ? projects.lastIndex { $0.folder?.isOrbitStarter == true } : nil
        let title = previous.map { projects[$0].name } ?? uniqueName(for: name)
        let project = WebProject(id: folder.id, name: title, folder: folder)
        do {
            try folder.register(named: project.name)
        } catch {
            // The starter can already contain another tab’s edits. Its
            // durable index lets Open Orbit retry a missing receipt.
            if !folder.isOrbitStarter {
                ShakerFiles.delete(folder.id)
                folder.removeSources()
            }
            throw BrowserSelection.Failure.storage
        }
        // A different tab removed this starter. Retire only the stale
        // sidebar row and keep any unsaved text reachable for Save a Copy.
        if let previous, let old = projects[previous].folder {
            if old.text != nil && !old.saved {
                old.retireOrbitStarter()
                projects[previous].name = uniqueName(for: "Orbit (Removed)")
            } else {
                projects.remove(at: previous)
            }
        }
        projects.append(project)
        select(folder.id)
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
        #if os(WASI)
        let folder = projects.first(where: { $0.id == id })?.folder
        folder?.removeSources()
        #endif
        projects.removeAll { $0.id == id }
        ShakerFiles.delete(id)
        if selection == id { selection = projects.first?.id }
        #if os(WASI)
        if let selection { select(selection) } else { ShakerFiles.delete(ShakerFiles.selectionPath) }
        if folder != nil { return }
        #endif
        save()
    }

    func select(_ id: String) {
        selection = id
        #if os(WASI)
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
