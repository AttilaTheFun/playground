import Foundation
import ShakerEditorDescription
import ShakerMedia

/// Static descriptions of the representations of a package. Indexing a document
/// never executes its manifest, expands a macro, or instantiates a plug-in.
public struct ProjectContent: Sendable {
    public struct Item: Identifiable, Hashable, Sendable {
        public enum Mode: Hashable, Sendable {
            case design(String)
            case inspector(String)
            case studio(String, declaration: Bool)
            case media
            case extensionEditor(String)
        }

        public let id: String
        public let documentID: String
        public let path: String
        public let line: Int
        public let name: String
        public let editor: String
        public let registrationID: String?
        public let symbol: String
        public let mode: Mode
        public let isFrozen: Bool
        public let declaration: StudioDocument.EditorLocation?

        /// A launch can sit beside the factory or its authoring declaration.
        /// Edits always resolve to the actual model in the factory.
        public func line(in file: String) -> Int? {
            if let declaration, declaration.path == file { return declaration.line }
            return file == path ? line : nil
        }
    }

    /// One declaration can have several representations. A document is
    /// identified independently of the registered editor or its display name.
    public struct Document: Identifiable, Sendable {
        public let primary: Item
        public let representations: [Item]
        public var id: String { primary.documentID }
    }

    public let documents: [Document]

    /// Once an author declares a Studio entry point for a target, other
    /// literal nodes in that target are implementation details. Files still
    /// offers an editor for each of them. Targets without a declaration
    /// keep their automatically discovered scenes.
    public let gallery: [Document]

    public func representations(of entry: Item) -> [Item] {
        documents.first { $0.id == entry.documentID }?.representations ?? []
    }

    public let configuration: EditorConfiguration
    public let problem: String?
    public let items: [Item]
    public let index: EditableSource
    public let sources: [String: String]
    public let revisions: [String: String]
    private let declarations: [String: String]
    private let files: [String: IndexedFile]
    private let projection: UUID
    private let readProblem: String?

    private struct IndexedFile: Sendable {
        let recipe: MediaDocument?
        let recipeID: UUID?
        let line: Int
        let declaresModel: Bool
        let sites: [StudioDocument.Site]
        let titles: StudioDocument.TitleEntry?

        init(path: String, source: String, studio: Bool) {
            if source.contains("ShakerMedia"), let document = try? MediaDocument(swiftSource: source) {
                recipe = document
                recipeID = UUID()
                line = 1 + (source.components(separatedBy: "\n").firstIndex {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix("#Editor")
                } ?? 0)
                declaresModel = false
                sites = []
                titles = nil
            } else {
                recipe = nil
                recipeID = nil
                line = 1
                declaresModel = source.contains("@Editable") || source.contains("#Editor")
                sites = studio ? StudioDocument.sites(in: source) : []
                titles = studio ? StudioDocument.TitleEntry(path: path, source: source, sites: sites) : nil
            }
        }
    }

    /// A media recipe has no dependency on Swift in other files. A Studio
    /// model can depend on shared defaults, helpers and authoring declarations.
    /// A fresh directory scan renews all revisions, including external assets.
    public func projectionRevision(for document: Document) -> UUID {
        files[document.primary.path]?.recipeID ?? projection
    }

    /// Reuse only parsed, immutable facts from the same source snapshot. All
    /// cross-file bindings, including ambiguity checks, are resolved afresh.
    public func replacingSource(at path: String, with text: String, revision: String) -> Self {
        var updated = sources
        let changed = sources[path]?.utf8.elementsEqual(text.utf8) != true
        if changed { updated[path] = text }
        return Self(sources: updated, revisions: [path: revision], problem: readProblem,
                    previous: self, changed: changed ? path : nil)
    }

    public func items(in path: String) -> [Item] { items.filter { $0.line(in: path) != nil } }

    /// A file switch can cancel an index update after the draft was saved.
    /// A later incremental update to a different file cannot recover that edit.
    public func includes(_ draft: SourceDraft, at path: String) -> Bool {
        revisions[path] == draft.revision
    }

    /// Validate the source snapshot used by a visual control before switching
    /// files or recording history. Studio depends on the model's defaults but
    /// can only change the instance. Only Inspector can edit a separate model.
    public func checkVisualEdit(_ item: Item, writing path: String, in folder: SwiftPackageFolder,
                                active: String, draft: SourceDraft) throws {
        guard items.contains(item), revisions[active] == nil || includes(draft, at: active) else {
            throw EditableSource.Failure.stale
        }
        var dependencies: Set<String> = [item.path]
        if sources["Editor.swift"] != nil { dependencies.insert("Editor.swift") }
        var permitted = path == item.path
        switch item.mode {
        case .inspector(let id), .design(let id), .extensionEditor(let id), .studio(let id, declaration: true):
            guard let model = index.sites.first(where: { $0.id == id })?.modelPath else {
                throw EditableSource.Failure.stale
            }
            dependencies.insert(model)
            if case .inspector = item.mode, path == model { permitted = true }
        case .media, .studio(_, declaration: false): break
        }
        guard permitted else { throw EditableSource.Failure.stale }
        for member in dependencies {
            guard let expected = sources[member] else { throw EditableSource.Failure.stale }
            if member == active {
                guard expected.utf8.elementsEqual(draft.text.utf8) else { throw EditableSource.Failure.stale }
            } else {
                guard let file = try? folder.open(member), file.draft.elementsEqual(expected.utf8) else {
                    throw EditableSource.Failure.stale
                }
            }
        }
    }

    public func design(_ item: Item) -> DesignDocument? {
        guard case .design(let id) = item.mode, items.contains(item),
              let site = index.sites.first(where: { $0.id == id }) else { return nil }
        return DesignDocument(site: site, index: index, configuration: configuration)
    }

    public func rewrite(_ next: DesignDocument.Model, from original: DesignDocument) throws -> EditableSource.Change? {
        try original.rewrite(next, index: index, configuration: configuration, sources: declarations, revisions: revisions)
    }

    public func studio(_ item: Item) -> StudioDocument? {
        guard case .studio(let reference, let declaration) = item.mode else { return nil }
        if declaration { return StudioDocument(index: index, siteID: reference) }
        guard let source = sources[item.path] else { return nil }
        return StudioDocument(source: source, siteID: reference, sites: files[item.path]?.sites ?? [])
    }

    /// Resolve only the sidecar associated with this indexed declaration.
    /// The caller can continue editing the source model on a missing or stale
    /// capture. File access and validation belong on a background task.
    public func studioWithContext(_ item: Item, in package: SwiftPackageFolder) throws -> StudioDocument? {
        guard items.contains(item), let model = studio(item) else { return nil }
        guard let declaration = item.declaration, let inventory = package.inventory,
              inventory.omission == nil,
              inventory.resourcePaths.contains(where: { $0.utf8.elementsEqual(declaration.companionPath.utf8) })
        else { return model }
        try Task.checkCancellation()
        let bytes = try ProjectExport.read(declaration.companionPath, in: package.directory,
                                           limit: StudioDocument.companionByteLimit)
        try Task.checkCancellation()
        return try model.loadingCompanion(bytes, for: declaration, in: sources)
    }

    public func media(_ item: Item) -> MediaDocument? {
        guard case .media = item.mode else { return nil }
        return files[item.path]?.recipe
    }

    public static func displayName(_ path: String) -> String {
        let base = path.split(separator: "/").last.map(String.init) ?? path
        let text = base.hasSuffix(".swift") ? String(base.dropLast(6)) : base
        var name = ""
        var last: Character?
        for character in text {
            if character == "_" || character == "-" { name.append(" ") }
            else {
                if last?.isLowercase == true && character.isUppercase { name.append(" ") }
                name.append(character)
            }
            last = character
        }
        return name
    }

    /// Every entry is tied to a particular declaration. A list position is
    /// never used to select a model after a file is edited.
    public init(sources: [String: String], revisions: [String: String] = [:], problem: String? = nil) {
        self.init(sources: sources, revisions: revisions, problem: problem, previous: nil, changed: nil)
    }

    private init(sources: [String: String], revisions: [String: String], problem: String?,
                 previous: Self?, changed: String?) {
        self.sources = sources
        self.revisions = revisions
        self.readProblem = problem
        projection = changed == nil ? (previous?.projection ?? UUID()) : UUID()
        let config: EditorConfiguration
        do {
            config = try sources["Editor.swift"].map { try EditorConfiguration(manifest: $0) } ?? .standard
            self.problem = problem
        } catch {
            config = .init(editors: [.source])
            self.problem = error.localizedDescription
        }
        configuration = config
        let studio = config.editors.contains(.studio)
        let canReuse = previous?.configuration.editors.contains(.studio) == studio
        var indexByPath = [String: IndexedFile]()
        for (path, text) in sources where path != "Editor.swift" && path != "Package.swift" {
            if canReuse, path != changed, let old = previous?.files[path] {
                indexByPath[path] = old
            } else {
                indexByPath[path] = IndexedFile(path: path, source: text, studio: studio)
            }
        }
        files = indexByPath
        let declarations = sources.filter { indexByPath[$0.key]?.declaresModel == true }
        self.declarations = declarations
        let models = EditableSource(sources: declarations, revisions: revisions)
        index = models
        let locations = studio && sources.count <= 4096
            ? StudioDocument.editorLocations(indexByPath.values.compactMap(\.titles)) : [:]
        var results = [Item]()
        var used = Set<String>()
        func add(_ path: String, _ line: Int, _ name: String, _ mode: Item.Mode, _ registration: EditorRegistration?,
                 reference: String, frozen: Bool = false, declaration: StudioDocument.EditorLocation? = nil) {
            let key = "\(path.utf8.count):\(path):\(registration?.id ?? "fields"):\(reference)"
            guard results.count < 4096, used.insert(key).inserted else { return }
            let subject = "\(path.utf8.count):\(path):\(reference)"
            results.append(Item(id: key, documentID: subject, path: path, line: line, name: name, editor: registration?.name ?? "Inspector",
                                registrationID: registration?.id, symbol: registration?.symbol ?? "slider.horizontal.3", mode: mode, isFrozen: frozen, declaration: declaration))
        }
        for path in sources.keys.sorted() where results.count < 4096 {
            guard let file = indexByPath[path] else { continue }
            if let recipe = file.recipe {
                let pair: (EditorRegistration, Bool)
                switch recipe {
                case .image(let image): pair = (.image, image.frozen != nil)
                case .audio(let audio): pair = (.audio, audio.frozen != nil)
                case .deck: pair = (.deck, false)
                case .document: pair = (.document, false)
                case .spreadsheet: pair = (.spreadsheet, false)
                }
                guard config.editors.contains(pair.0) else { continue }
                add(path, file.line, Self.displayName(path), .media, pair.0, reference: "media", frozen: pair.1)
                continue
            }
            if studio {
                let sites = file.sites
                // One launch per scene. Selection inside Studio can move among
                // the objects belonging to that scene.
                var scenes = Set<Int>()
                for site in sites where scenes.insert(site.scene).inserted {
                    let focus = sites.first { $0.scene == site.scene && $0.shape != "box" } ?? site
                    let name = Self.displayName(path)
                    let declaration = locations[path]?[focus.id]
                    let title = declaration?.title ?? (scenes.count == 1 ? name : "\(name) · \(focus.name)")
                    add(path, focus.line, title, .studio(focus.id, declaration: false), .studio, reference: "scene:\(focus.id)",
                        declaration: declaration)
                }
            }
        }
        let guests = GuestEditorCatalog(configuration: config, inventory: nil)
        for site in models.sites where results.count < 4096 {
            let title = site.name.isEmpty ? Self.displayName(site.path) : site.name
            if studio, StudioDocument(index: models, siteID: site.id) != nil {
                add(site.path, site.line, title, .studio(site.id, declaration: true), .studio, reference: site.id)
            }
            if !site.fields.isEmpty, let design = DesignDocument.registration(for: site, in: config) {
                add(site.path, site.line, title, .design(site.id), design, reference: site.id)
            }
            for guest in guests.matching(site) {
                add(site.path, site.line, title, .extensionEditor(site.id), guest.registration, reference: site.id)
            }
            if !site.fields.isEmpty {
                add(site.path, site.line, title, .inspector(site.id), nil, reference: site.id)
            }
        }
        // An explicit editor order applies within a site. Inspector is the
        // fallback. Two separate declarations with the same title stay separate.
        let priorities = Dictionary(config.editors.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
        func order(_ item: Item) -> Int { item.registrationID.flatMap { priorities[$0] } ?? Int.max }
        items = results.sorted { ($0.path, $0.line, order($0)) < ($1.path, $1.line, order($1)) }
        let groups = Dictionary(grouping: items, by: \.documentID)
        var seen = Set<String>()
        let grouped: [Document] = items.compactMap { item in
            guard seen.insert(item.documentID).inserted, let entries = groups[item.documentID] else { return nil }
            return Document(primary: item, representations: entries)
        }
        documents = grouped
        func module(_ path: String) -> String? {
            let parts = path.split(separator: "/", maxSplits: 2)
            guard parts.count == 3, parts[0] == "Sources" else { return nil }
            return String(parts[1])
        }
        let curated = Set(grouped.compactMap { document in
            document.primary.declaration.flatMap { module($0.modelPath) }
        })
        gallery = grouped.filter { document in
            let item = document.primary
            guard case .studio(_, declaration: false) = item.mode,
                  item.declaration == nil, let target = module(item.path) else { return true }
            return !curated.contains(target)
        }
    }

    /// Read only regular, indexed Swift files through the package's directory
    /// grant. Missing or over-budget files cannot become writable editors.
    public static func read(_ folder: SwiftPackageFolder, replacing path: String? = nil,
                            with draft: SourceDraft? = nil) throws -> Self {
        var budget = 32 * 1024 * 1024
        var sources = [String: String]()
        var revisions = [String: String]()
        var problem: String?
        let order = ["Editor.swift", path].compactMap { $0 }.filter { folder.paths.contains($0) }
        let paths = order + folder.paths.filter { !order.contains($0) && $0 != "Package.swift" }
        for candidate in paths.prefix(4096) {
            try Task.checkCancellation()
            let text: String
            if candidate == path, let draft {
                text = draft.text
                revisions[candidate] = draft.revision
            } else if let file = try? folder.open(candidate), let value = String(data: file.draft, encoding: .utf8) {
                text = value
            } else {
                problem = "Some Swift files couldn’t be read. Refresh the project to try again."
                if candidate == "Editor.swift" { sources[candidate] = "" }
                continue
            }
            guard text.utf8.count <= budget else {
                problem = "Only part of the package could be indexed. Use Files to open another source."
                break
            }
            budget -= text.utf8.count
            sources[candidate] = text
        }
        if paths.count > 4096 { problem = "Only the first 4,096 sources were indexed." }
        try folder.directory.check()
        return Self(sources: sources, revisions: revisions, problem: problem)
    }

    public func guest(for item: Item, inventory: PackageInventory?) -> GuestEditorCatalog.Entry? {
        guard case .extensionEditor(let id) = item.mode, items.contains(item),
              let site = index.sites.first(where: { $0.id == id }) else { return nil }
        return GuestEditorCatalog(configuration: configuration, inventory: inventory)
            .matching(site).first { $0.id == item.registrationID }
    }

    @MainActor public func rewrite(_ reply: Data, from guest: WasmEditorSession) throws -> EditableSource.Change {
        try guest.rewrite(reply, sources: declarations, revisions: revisions)
    }

    public func rewrite(_ edit: EditableSource.Edit, siteID: String, field: String) throws -> EditableSource.Change {
        return try index.rewrite(edit, site: siteID, field: field, sources: declarations, revisions: revisions)
    }
}
