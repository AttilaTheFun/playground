#if os(WASI) || os(Android) || SHAKER_BROWSER_FOLDER_TESTS
import Foundation
import Observation
import ShakerEditorDescription
import ShakerMedia

/// The picker hands over names and sizes first. No file contents are
/// requested until Swift has checked the whole selection.
struct BrowserSelection {
    struct Entry: Decodable {
        let path: String
        let size: Int
    }
    struct Source {
        let index: Int
        let path: String
        let size: Int

        /// IndexedDB stores strings. Opaque resources stay in their own
        /// immutable slots, never interpreted as text or passed to a compiler.
        func storedValue(_ data: Data) throws -> String {
            guard data.count == size else { throw Failure.encoding }
            if BrowserSelection.isResource(path) { return data.base64EncodedString() }
            guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw Failure.encoding }
            return text
        }
    }

    enum Failure: LocalizedError {
        case invalid, empty, large, editLimit, encoding, storage

        var errorDescription: String? {
            switch self {
            case .invalid: "Choose one folder with distinct, relative Swift file paths."
            case .empty: "This folder has no Swift files. Choose a Swift package or a folder of Swift sources."
            case .large: "Choose a smaller folder. A project copy can contain 2,048 files up to 16 MiB in total."
            case .editLimit: "This edit would exceed the 16 MiB project limit. Reduce the project size and try again. No files changed."
            case .encoding: "A Swift file changed during import or contains invalid UTF-8. Check the original and try again."
            case .storage: "Couldn’t save the project copy. Check available storage."
            }
        }
    }

    let title: String
    let sources: [Source]

    init(_ entries: [Entry], archive: Bool = false) throws {
        var folder: String?
        var paths = Set<String>()
        var files: [Source] = []
        var remaining = 16 * 1024 * 1024
        for (index, entry) in entries.enumerated() {
            let parts = try Self.parts(entry.path)
            guard let first = parts.first, parts.count > 1, entry.size >= 0 else { throw Failure.invalid }
            if let folder, !first.utf8.elementsEqual(folder.utf8) { throw Failure.invalid }
            folder = first
            let relative = parts.dropFirst()
            let path = relative.joined(separator: "/")
            guard Self.includes(relative, archive: archive) else { continue }
            guard paths.insert(path).inserted else { throw Failure.invalid }
            guard files.count < 2_048, entry.size <= remaining else { throw Failure.large }
            files.append(Source(index: index, path: path, size: entry.size))
            remaining -= entry.size
        }
        guard let folder, !files.isEmpty else { throw Failure.empty }
        title = folder
        sources = files.sorted { $0.path < $1.path }
    }

    fileprivate static func parts(_ path: String) throws -> [String] {
        guard path.utf8.count <= 2_048, !path.utf8.contains(92),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalid }
        let parts = path.utf8.split(separator: 47, omittingEmptySubsequences: false)
        guard parts.count <= 66, parts.allSatisfy({
            !$0.isEmpty && $0.count <= 255 && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8)
        }) else { throw Failure.invalid }
        return parts.map { String(decoding: $0, as: UTF8.self) }
    }

    static let metadata: Set<String> = ["README.md", "Package.resolved"]

    static func isResource(_ path: String) -> Bool {
        !metadata.contains(path) && !path.lowercased().hasSuffix(".swift")
    }

    fileprivate static func includes(_ path: ArraySlice<String>, archive: Bool) -> Bool {
        guard archive || path.last?.lowercased().hasSuffix(".swift") == true else { return false }
        return path.allSatisfy {
            !$0.hasPrefix(".") && !$0.hasPrefix("bazel-")
                && !["build", "DerivedData", "node_modules"].contains($0)
        }
    }
}

/// Append a new recipe, or an immutable resource plus its Swift edit.
/// Existing numeric slots never move, even when the recipe is undone.
struct BrowserPublication: Encodable, Sendable {
    let paths: [String]
    /// One value for each new slot at the end of paths, in the same order.
    let values: [String]
    let slot: Int?
    let source: String?
    let expected: [Int: String]
}

/// New files can only be appended. Check the count alongside the mutable
/// sources so that a concurrent import cannot invalidate the size estimate.
struct BrowserRevision: Encodable, Sendable {
    let count: Int
    let expected: [Int: String]
}

/// Source bytes have one home across tabs. Replacing them requires checking
/// the last saved text and writing the new value in a single transaction.
struct BrowserSources: Sendable {
    let create: @MainActor @Sendable (String, [String]) async throws -> Void
    let readMany: @MainActor @Sendable (String, [Int]) async throws -> [String]
    let replace: @MainActor @Sendable (String, Int, String, String) async throws -> Bool
    let replaceChecked: @MainActor @Sendable (String, Int, BrowserRevision, String) async throws -> Bool
    let remove: @MainActor @Sendable (String) async throws -> Void

    var publishedPaths: @MainActor @Sendable (String) async throws -> [String]? = { _ in nil }
    var publish: @MainActor @Sendable (String, BrowserPublication) async throws -> Bool = { _, _ in false }

    @MainActor
    func read(_ id: String, _ slot: Int) async throws -> String {
        guard let value = try await readMany(id, [slot]).first else { throw BrowserSelection.Failure.storage }
        return value
    }
}

/// The names supplied by the picker are display metadata only. Source
/// keys use an app-generated ID and numeric slots, so even a source named
/// App.swift cannot become a template or a launch hook.
@Observable
final class BrowserFolder: Equatable {
    static func == (lhs: BrowserFolder, rhs: BrowserFolder) -> Bool { lhs === rhs }

    struct Item: Identifiable {
        let id: String
        let name: String
        let children: [Item]?
        let slot: Int?
    }

    private final class Directory {
        var folders: [String: Directory] = [:]
        var files: [Item] = []

        func insert(_ path: String, at slot: Int) throws {
            let parts = try BrowserSelection.parts(path)
            guard let name = parts.last, BrowserSelection.includes(parts[...], archive: true) else { throw BrowserSelection.Failure.invalid }
            var folder = self
            for part in parts.dropLast() {
                if let child = folder.folders[part] {
                    folder = child
                } else {
                    let child = Directory()
                    folder.folders[part] = child
                    folder = child
                }
            }
            folder.files.append(Item(id: path, name: name, children: nil, slot: slot))
        }

        func items(prefix: String = "") -> [Item] {
            func ordered(_ a: String, _ b: String) -> Bool {
                (a.lowercased(), a) < (b.lowercased(), b)
            }
            let manifest = files.filter { $0.id == "Package.swift" }
            let directories = folders.keys.sorted(by: ordered).map { name in
                let id = prefix + name + "/"
                return Item(id: id, name: name, children: folders[name]?.items(prefix: id), slot: nil)
            }
            return manifest + directories + files.filter { $0.id != "Package.swift" }.sorted { ordered($0.name, $1.name) }
        }
    }

    let id: String
    private(set) var items: [Item]
    private(set) var isExamples = false
    private let directory: URL
    private let sources: BrowserSources
    private(set) var paths: [String]
    @ObservationIgnored lazy var quickOpen = ProjectQuickOpen(paths: paths)
    private(set) var package: PackageSummary?
    private(set) var product = ""
    private(set) var manifest: String?
    private(set) var revision = UUID()
    private(set) var content: BrowserContent?
    private(set) var writingContent = false
    private(set) var mediaProgress: String?
    var mediaBusy: Bool { writingContent || mediaProgress != nil }
    private(set) var contentError: String?
    private(set) var prefersContent: Bool?
    var inspecting: String? {
        didSet {
            guestEditorID = nil
            showingDesign = false
            guestOpening = UUID()
            if inspecting == nil { studio = nil; media = nil }
        }
    }
    private var showingDesign = false
    var design: DesignDocument? {
        guard showingDesign, let content, let site else { return nil }
        return DesignDocument(site: site, index: content.index, configuration: content.configuration)
    }
    private var guestEditorID: String?
    private(set) var guestOpening = UUID()
    var guestEditor: GuestEditorCatalog.Entry? {
        guard let inspecting, let guestEditorID else { return nil }
        return content?.guestEditors(for: inspecting).first { $0.id == guestEditorID }
    }
    private(set) var studio: StudioDocument?
    private(set) var media: MediaDocument?
    private var recentImport: ProjectMediaImport?
    var unusedImport: ProjectMediaImport? {
        guard let media, let recentImport, recentImport.unused(by: media, at: path) else { return nil }
        return recentImport
    }
    var hasContent: Bool {
        content?.entries.isEmpty == false || package?.products.isEmpty == false
    }
    var showContent: Bool {
        guard let content, hasContent else { return false }
        return prefersContent ?? (content.configuration.navigator == .content)
    }
    var site: EditableSource.Site? { content?.index.sites.first { $0.id == inspecting } }
    var canUndo: Bool { content?.undo != nil }
    var isRedo: Bool { content?.undo?.redo == true }
    @ObservationIgnored private var indexing: Task<Void, Never>?
    var reveal = UUID()
    private var preferredProduct = ""
    private var restoredSlot: Int?
    private(set) var selected = 0
    private(set) var text: String?
    private(set) var error: String?
    private(set) var conflict = false
    private var original: String?
    private var needsSave = false
    var saved: Bool { !needsSave && text != nil }
    @ObservationIgnored private var opening: UUID?
    @ObservationIgnored private var saving: Task<Bool, Never>?
    // Resource slots are immutable. Keep their byte counts so dragging a
    // control does not keep fetching unrelated images, recordings or modules.
    @ObservationIgnored private var resourceSizes = [Int: Int]()

    var path: String { paths.indices.contains(selected) ? paths[selected] : "" }
    var isResource: Bool { BrowserSelection.isResource(path) }

    /// New projects use the same editor and storage as a picked folder.
    /// The display name is a manifest literal, never a path or module name.
    @MainActor
    static func create(named name: String, template: ProjectTemplate, in root: URL,
                       sources: BrowserSources) async throws -> BrowserFolder {
        let files = try template.files(named: name)
        let package = try BrowserPackage(files: files)
        let entry = package.summary.flatMap { summary in
            summary.openingSource(for: summary.preferredProduct(""), in: files.keys.sorted()) { path, limit in
                guard let data = files[path], data.count <= limit else { return nil }
                return String(data: data, encoding: .utf8)
            }
        }
        return try await package.copy(in: root, sources: sources, initialFile: entry)
    }

    /// A fresh UUID on every explicit import keeps even two folders of the
    /// same name separate, including their runs' files and preferences.
    @MainActor
    static func copy(_ selection: BrowserSelection, in root: URL, sources: BrowserSources, initialFile: String? = nil,
                     read: (Int) async throws -> Data) async throws -> BrowserFolder {
        let id = "folder-" + UUID().uuidString
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            var files: [String] = []
            for file in selection.sources {
                files.append(try file.storedValue(await read(file.index)))
            }
            let copy = try indexed(id: id, paths: selection.sources.map(\.path), initialFile: initialFile,
                                   in: root, sources: sources)
            do { try await sources.create(id, files) }
            catch { throw BrowserSelection.Failure.storage }
            for (slot, file) in selection.sources.enumerated() where BrowserSelection.isResource(file.path) {
                copy.resourceSizes[slot] = file.size
            }
            return copy
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// A second tab may share the same sources with a different home
    /// snapshot. Restore the original slot order, even across app updates.
    static func examplesCopy(id: String, paths: [String], initialFile: String?,
                             in root: URL, sources: BrowserSources) throws -> BrowserFolder {
        guard isFolderID(id) else { throw BrowserSelection.Failure.invalid }
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = try indexed(id: id, paths: paths, initialFile: initialFile, in: root, sources: sources)
        folder.isExamples = true
        return folder
    }

    /// A displaced draft remains available in this tab until it closes.
    func retireExamples() { isExamples = false }

    private static func indexed(id: String, paths: [String], initialFile: String?,
                                in root: URL, sources: BrowserSources) throws -> BrowserFolder {
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try JSONEncoder().encode(paths).write(to: directory.appendingPathComponent("paths.json"))
        let selected = directory.appendingPathComponent("selected")
        if let initialFile, !FileManager.default.fileExists(atPath: selected.path) {
            guard let slot = paths.firstIndex(of: initialFile) else { throw BrowserSelection.Failure.invalid }
            try Data(String(slot).utf8).write(to: selected)
        }
        guard let copy = restore(id: id, in: root, sources: sources), !copy.items.isEmpty else {
            throw BrowserSelection.Failure.storage
        }
        return copy
    }

    private static func isFolderID(_ id: String) -> Bool {
        id.hasPrefix("folder-") && UUID(uuidString: String(id.dropFirst(7))) != nil
    }

    static func restore(id: String, in root: URL, sources: BrowserSources) -> BrowserFolder? {
        guard isFolderID(id) else { return nil }
        return BrowserFolder(id: id, directory: root.appendingPathComponent(id, isDirectory: true), sources: sources)
    }

    /// Isomer persists changed paths independently. A receipt belongs only
    /// to the tab creating this copy. Selecting, saving, or removing a
    /// different project can never rewrite it from another tab's snapshot.
    private struct Receipt: Codable {
        let name: String
        let created: Date
        let examplesCopy: Bool?
    }

    func register(named name: String) throws {
        try JSONEncoder().encode(Receipt(name: name, created: Date(), examplesCopy: isExamples ? true : nil))
            .write(to: directory.appendingPathComponent("project.json"))
    }

    static func registered(in root: URL, sources: BrowserSources) -> [(folder: BrowserFolder, name: String)] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return ids.compactMap { id -> (String, Receipt)? in
            guard isFolderID(id),
                  let data = try? Data(contentsOf: root.appendingPathComponent(id).appendingPathComponent("project.json")),
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else { return nil }
            return (id, receipt)
        }
        .sorted { ($0.1.created, $0.0) < ($1.1.created, $1.0) }
        .map { id, receipt in
            let folder = BrowserFolder(id: id, directory: root.appendingPathComponent(id, isDirectory: true), sources: sources)
            folder.isExamples = receipt.examplesCopy == true
            return (folder, receipt.name)
        }
    }

    private init(id: String, directory: URL, sources: BrowserSources) {
        self.id = id
        self.directory = directory
        self.sources = sources
        do {
            let data = try Data(contentsOf: directory.appendingPathComponent("paths.json"))
            let paths = try JSONDecoder().decode([String].self, from: data)
            let items = try Self.tree(paths)
            self.paths = paths
            self.items = items
            preferredProduct = (try? String(contentsOf: directory.appendingPathComponent("product"), encoding: .utf8)) ?? ""
            let mode = try? String(contentsOf: directory.appendingPathComponent("navigator"), encoding: .utf8)
            prefersContent = mode.map { $0 == "content" }
            let last = try? String(contentsOf: directory.appendingPathComponent("selected"), encoding: .utf8)
            restoredSlot = last.flatMap(Int.init)
            selected = last.flatMap(Int.init).flatMap { paths.indices.contains($0) ? $0 : nil }
                ?? paths.firstIndex(of: "Package.swift") ?? 0
        } catch {
            paths = []
            items = []
            self.error = "This project copy is incomplete. Reopen the original folder to create another copy."
        }
    }

    private static func tree(_ paths: [String]) throws -> [Item] {
        guard (1...2_048).contains(paths.count), Set(paths).count == paths.count else {
            throw BrowserSelection.Failure.invalid
        }
        let tree = Directory()
        for (slot, path) in paths.enumerated() { try tree.insert(path, at: slot) }
        return tree.items()
    }

    /// paths.json is a receipt for the original import. New members live
    /// alongside their bytes so another tab cannot roll back the index.
    @MainActor
    func syncPaths() async throws {
        guard let newer = try await sources.publishedPaths(id), newer != paths else { return }
        guard newer.count > paths.count, newer.starts(with: paths, by: { $0.utf8.elementsEqual($1.utf8) }),
              newer.dropFirst(paths.count).allSatisfy({ BrowserSelection.isResource($0) || BrowserProgram.isSource($0) })
        else { throw ProjectExportError.changed }
        let items = try Self.tree(newer)
        adopt(newer, items)
        revision = UUID()
    }

    private func adopt(_ newer: [String], _ items: [Item]) {
        self.paths = newer
        self.items = items
        quickOpen = ProjectQuickOpen(paths: newer)
    }

    /// Only the root manifest is metadata. Its paths can narrow the copies
    /// already in this folder, never cause a filesystem read or download.
    private func updateManifest(_ source: String) {
        guard manifest?.utf8.elementsEqual(source.utf8) != true else { return }
        manifest = source
        package = source.utf8.count <= 65_536 ? PackageSummary(source: Data(source.utf8)) : nil
        product = package?.preferredProduct(preferredProduct) ?? ""
    }

    @discardableResult
    @MainActor
    func chooseProduct(_ name: String) -> Bool {
        guard !writingContent else { return false }
        guard package?.products.contains(where: { $0.name == name }) == true else { return false }
        do {
            try Data(name.utf8).write(to: directory.appendingPathComponent("product"))
            preferredProduct = name
            product = name
            revision = UUID()
            inspecting = nil
            refreshContent()
            return true
        } catch {
            self.error = "Couldn’t remember the product in this project."
            return false
        }
    }

    /// Open a source belonging directly to the product before considering its
    /// local dependencies. The manifest and its paths remain display data.
    func productFile(_ product: PackageSummary.Product) -> Int? {
        let entry = package?.openingSource(for: product.name, in: paths) { path, _ in
            content?.sources[path]
        }
        return entry.flatMap { paths.firstIndex(of: $0) }
    }

    @MainActor
    func read(_ slots: [Int]) async throws -> [String] {
        guard slots.allSatisfy(paths.indices.contains) else { throw BrowserSelection.Failure.invalid }
        let values = try await sources.readMany(id, slots)
        guard values.count == slots.count else { throw BrowserSelection.Failure.storage }
        return values
    }

    /// A newer selection or keystroke cancels an outstanding read. Never
    /// replace a draft on a failed load or an ordinary sidebar selection.
    @MainActor
    @discardableResult
    func select(_ initial: Int, discardDraft: Bool = false, waitForIndex: Bool = false) async -> Bool {
        var slot = initial
        guard !writingContent, paths.indices.contains(slot) else { return false }
        let request = UUID()
        opening = request
        if let saving { _ = await saving.value }
        guard opening == request, !needsSave || (discardDraft && slot == selected) else { return false }
        do {
            try await syncPaths()
            guard opening == request else { return false }
            if text == nil, slot == selected, let restoredSlot, paths.indices.contains(restoredSlot) { slot = restoredSlot }
            self.restoredSlot = nil
            let root = paths.firstIndex(of: "Package.swift")
            var slots = [slot]
            if let root, root != slot { slots.append(root) }
            let values = try await read(slots)
            guard opening == request else { return false }
            let next = values[0]
            if root != nil, let declaration = values.last { updateManifest(declaration) }
            try Data(String(slot).utf8).write(to: directory.appendingPathComponent("selected"))
            selected = slot
            inspecting = nil
            text = next
            original = next
            error = nil
            needsSave = false
            conflict = false
            revision = UUID()
            if waitForIndex {
                indexing?.cancel()
                await loadContent()
            } else {
                refreshContent()
            }
            return true
        } catch {
            if opening == request { self.error = "Couldn’t open \(paths[slot]) in this project." }
            return false
        }
    }

    @MainActor
    func edit(_ value: String, slot: Int) {
        guard !writingContent, slot == selected, text != nil, !BrowserSelection.isResource(path) else { return }
        opening = nil
        text = value
        revision = UUID()
        needsSave = true
        startSave()
    }

    /// Only one replacement is in flight. Keystrokes during it are saved
    /// against its result, without losing the latest editor text.
    @MainActor
    private func startSave() {
        guard saving == nil, !conflict else { return }
        saving = Task { @MainActor in
            defer { saving = nil }
            while needsSave, let value = text, let previous = original {
                do {
                    guard try await sources.replace(id, selected, previous, value) else {
                        conflict = true
                        error = "This file changed in another editor or was removed. Autosave paused. Save a copy of your edits before reloading."
                        return false
                    }
                    original = value
                    needsSave = text?.utf8.elementsEqual(value.utf8) != true
                    if !needsSave && path == "Package.swift" { updateManifest(value) }
                    error = nil
                } catch {
                    self.error = "Your edits are still here. Check project storage and retry before switching files."
                    return false
                }
            }
            if !needsSave { refreshContent(afterTyping: true) }
            return !needsSave
        }
    }

    @MainActor
    @discardableResult
    func retry() async -> Bool {
        guard needsSave else { return await select(selected) }
        startSave()
        return await saving?.value ?? false
    }

    @MainActor
    func removeSources() async throws { try await sources.remove(id) }

    func useContent(_ value: Bool) {
        prefersContent = value
        try? Data((value ? "content" : "files").utf8).write(to: directory.appendingPathComponent("navigator"))
    }

    @MainActor
    private func refreshContent(afterTyping: Bool = false) {
        indexing?.cancel()
        indexing = Task { @MainActor [weak self] in
            if afterTyping { try? await Task.sleep(nanoseconds: 280_000_000) }
            guard !Task.isCancelled else { return }
            await self?.loadContent()
        }
    }

    @MainActor
    func loadContent() async {
        guard saved, !writingContent else { return }
        let request = revision
        // Editor declarations can be shared between products and live outside
        // every executable target. The build still uses only the target's files.
        let members = Set(paths.filter(BrowserProgram.isSource))
        let slots = paths.indices.filter { members.contains(paths[$0]) || ["Editor.swift", "Package.swift"].contains(paths[$0]) }
        do {
            let values = try await read(slots)
            guard revision == request, !writingContent, !Task.isCancelled else { return }
            let files = Dictionary(uniqueKeysWithValues: zip(slots, values))
            if let text, let other = files[selected], !text.utf8.elementsEqual(other.utf8) {
                throw EditableSource.Failure.stale
            }
            if let root = paths.firstIndex(of: "Package.swift"),
               files[root]?.utf8.elementsEqual(manifest?.utf8 ?? "".utf8) != true {
                throw EditableSource.Failure.stale
            }
            // Reusing an identical snapshot preserves undo across file and
            // product changes without repeatedly scanning large scenes.
            if let content, content.matches(files), inspecting == nil {
                contentError = nil
                return
            }
            let config = try paths.firstIndex(of: "Editor.swift").flatMap { files[$0] }.map {
                try EditorConfiguration(manifest: $0)
            } ?? .standard
            var current = BrowserContent(configuration: config, files: files, paths: paths, members: members)
            if let content, content.matches(files) {
                current.undo = content.undo
                current.resources = content.resources
            }
            content = current
            contentError = nil
            if let inspecting {
                if let entry = current.entries.first(where: { $0.id == inspecting }) {
                    if studio != nil { studio = current.studio(entry) }
                    if media != nil { media = try current.resolve(current.recipe(entry)) }
                } else { self.inspecting = nil }
            }
        } catch {
            guard revision == request, !Task.isCancelled else { return }
            content = nil
            inspecting = nil
            contentError = error.localizedDescription
        }
    }

    @MainActor
    func inspect(_ site: BrowserContent.Entry, showStudio: Bool = true, guestID: String? = nil) async {
        guard let slot = paths.firstIndex(of: site.path), !writingContent else { return }
        if slot != selected {
            guard await select(slot, waitForIndex: true) else { return }
        } else {
            // An explicit launch can arrive just before the debounced index
            // refresh. Also account for another tab saving a companion file.
            indexing?.cancel()
            do { try await syncPaths() }
            catch { contentError = error.localizedDescription; return }
            await loadContent()
        }
        guard saved, selected == slot, var snapshot = content,
              let current = snapshot.entries.first(where: { $0.id == site.id }) else { return }
        if let guestID, !snapshot.guestEditors(for: site.id).contains(where: { $0.id == guestID }) { return }
        let request = revision
        do {
            let recipe = try snapshot.recipe(current)
            let useStudio = showStudio && guestID == nil
            let contextPath = useStudio ? current.declaration?.companionPath : nil
            // Fetch only the selected editor's immutable inputs. A recipe
            // may have separate original and frozen resources. Missing
            // Studio context leaves the ordinary Swift model editable.
            let requested = recipe?.resourcePaths ?? [contextPath].compactMap { $0 }
            let slots = requested.compactMap { path in
                BrowserSelection.isResource(path) ? paths.firstIndex { $0.utf8.elementsEqual(path.utf8) } : nil
            }
            if slots.count != requested.count, recipe != nil { throw MediaFailure.missingResource }
            if !slots.isEmpty {
                let values = try await read(slots)
                guard request == revision, saved, !writingContent else { return }
                let resources = zip(slots, values).map { BrowserContent.Resource(slot: $0, path: paths[$0], encoded: $1) }
                if snapshot.resources != resources { snapshot.undo = nil }
                snapshot.resources = resources
                content = snapshot
            }
            media = try snapshot.resolve(recipe)
            inspecting = site.id
            guestEditorID = guestID
            showingDesign = useStudio && current.design != nil
            studio = useStudio && !showingDesign ? snapshot.studio(current) : nil
            if let contextPath, snapshot.resources.first?.path == contextPath, studio?.companion == nil {
                contentError = "The saved Studio context is unavailable or out of date. Showing editable objects only."
            } else {
                contentError = nil
            }
        } catch {
            guard revision == request else { return }
            inspecting = nil
            contentError = error.localizedDescription
        }
    }

    private var directories: Set<String> {
        var result = Set<String>()
        for path in paths {
            var parent = path[...]
            while let slash = parent.lastIndex(of: "/") {
                parent = parent[..<slash]
                if !result.insert(String(parent)).inserted { break }
            }
        }
        return result
    }

    var mediaLocations: [ProjectMediaOptions.Location] {
        guard let package, content?.configuration.allowsNewMedia == true, paths.count < 2_048 else { return [] }
        return ProjectMediaOptions.locations(in: package, project: id, directories: directories,
                                             resources: Set(paths.filter(BrowserSelection.isResource)))
    }

    func mediaOptions(at location: ProjectMediaOptions.Location) throws -> [ProjectMediaOptions.Source] {
        guard let content, mediaLocations.contains(location) else { throw ProjectMediaOptions.Issue.stale }
        return ProjectMediaOptions.sources(at: location, configuration: content.configuration)
    }

    func mediaPath(named name: String, at location: ProjectMediaOptions.Location) throws -> String {
        guard let package else { throw ProjectMediaOptions.Issue.target }
        return try ProjectMediaOptions.path(named: name, at: location, in: package, project: id,
                                            paths: paths, directories: directories)
    }

    @MainActor
    func createMedia(named name: String, source: ProjectMediaOptions.Source,
                     at location: ProjectMediaOptions.Location) async throws -> String {
        guard !writingContent, saved, let content, try mediaOptions(at: location).contains(source),
              text?.utf8.elementsEqual(content.files[selected]?.utf8 ?? "".utf8) == true ||
                content.files[selected] == nil else { throw ProjectMediaOptions.Issue.stale }
        opening = nil
        indexing?.cancel()
        writingContent = true
        defer { writingContent = false }
        let path = try mediaPath(named: name, at: location)
        let recipe = ProjectMediaOptions.recipe(source)
        var checked = content.files
        if case .resource(let file) = source {
            guard let slot = paths.firstIndex(where: { $0.utf8.elementsEqual(file.utf8) }) else {
                throw ProjectMediaOptions.Issue.resource
            }
            let encoded = try await sources.read(id, slot)
            var snapshot = content
            snapshot.resources = [.init(slot: slot, path: file, encoded: encoded)]
            _ = try snapshot.resolve(recipe)
            checked[slot] = encoded
        }
        let bytes = Data(try recipe.swiftSource().utf8)
        try await publish([(path, bytes)], checked: checked)
        revision = UUID()
        return path
    }

    /// Recheck the bounded inventory and preflight the resulting archive.
    /// An append and any associated recipe edit use one checked publication.
    @MainActor
    private func publish(_ additions: [(path: String, bytes: Data)], checked: [Int: String],
                         edit: (slot: Int, text: String)? = nil) async throws {
        guard !additions.isEmpty else { throw BrowserSelection.Failure.invalid }
        for file in additions { try ProjectExport.checkForPrivateMaterial(file.bytes, name: file.path) }
        if let edit { try ProjectExport.checkForPrivateMaterial(Data(edit.text.utf8), name: paths[edit.slot]) }
        let newer = paths + additions.map { $0.path }
        guard newer.count <= 2_048 else { throw BrowserSelection.Failure.large }
        let items = try Self.tree(newer)
        let expected = try await projectedSources(checked, edit: edit, additions: additions)
        let encoded = try additions.enumerated().map { i, file in
            try BrowserSelection.Source(index: paths.count + i, path: file.path, size: file.bytes.count)
                .storedValue(file.bytes)
        }
        let publication = BrowserPublication(paths: newer, values: encoded, slot: edit?.slot,
                                             source: edit?.text, expected: expected)
        guard try await sources.publish(id, publication) else { throw EditableSource.Failure.stale }
        for (i, file) in additions.enumerated() where BrowserSelection.isResource(file.path) {
            resourceSizes[paths.count + i] = file.bytes.count
        }
        adopt(newer, items)
    }

    /// A saved project must still fit the same Swift ZIP after editing and Undo.
    /// Count opaque resources as bytes, not as their base64 storage strings.
    @MainActor
    private func projectedSources(_ checked: [Int: String], edit: (slot: Int, text: String)?,
                                  additions: [(path: String, bytes: Data)] = []) async throws -> [Int: String] {
        var expected = checked
        let count = paths.count
        let missing = paths.indices.filter { checked[$0] == nil && resourceSizes[$0] == nil }
        let values = missing.isEmpty ? [] : try await read(missing)
        guard paths.count == count else { throw EditableSource.Failure.stale }
        let fetched = Dictionary(uniqueKeysWithValues: zip(missing, values))
        var entries = try paths.indices.map { i -> BrowserSelection.Entry in
            let size: Int
            if let cached = resourceSizes[i] {
                size = cached
            } else if let text = checked[i] ?? fetched[i] {
                if BrowserSelection.isResource(paths[i]) {
                    guard let data = Data(base64Encoded: text) else { throw BrowserSelection.Failure.storage }
                    size = data.count
                    resourceSizes[i] = size
                } else {
                    expected[i] = text
                    if let edit, i == edit.slot { size = max(text.utf8.count, edit.text.utf8.count) }
                    else { size = text.utf8.count }
                }
            } else { throw BrowserSelection.Failure.storage }
            return .init(path: "Project/" + paths[i], size: size)
        }
        entries += additions.map { .init(path: "Project/" + $0.path, size: $0.bytes.count) }
        do { _ = try BrowserSelection(entries, archive: true) }
        catch BrowserSelection.Failure.large { throw BrowserSelection.Failure.editLimit }
        return expected
    }

    /// Use a directory declared by this recipe's target. A loose source
    /// folder has no such destination and continues to embed small inputs.
    var mediaDirectory: String? {
        guard let package, let owner = package.sourceTarget(containing: path),
              let target = package.targets[owner] else { return nil }
        let prefix = target.path == "." ? "" : target.path + "/"
        let declared = target.resources.map { prefix + $0 }
        return ["Resources/" + owner, "Sources/" + owner + "/Resources", "Resources"].first {
            declared.contains($0) && !paths.contains($0)
        }
    }

    @discardableResult @MainActor
    func publishMedia(_ source: String, revision expected: UUID, asset: MediaPublication? = nil,
                      sheet: WorkbookEdit? = nil) async throws -> (UUID, MediaDocument?) {
        guard revision == expected, let content else { throw EditableSource.Failure.stale }
        guard source.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
        let editor = inspecting
        do {
            return try await replaceContent(content, slot: selected, value: source, redo: false, asset: asset, sheet: sheet)
        } catch EditableSource.Failure.stale {
            // A second tab saved during review. Keep the review and put
            // Refresh beside it until the user chooses the saved version.
            if revision == expected, editor != nil, inspecting == editor {
                contentError = "Refresh closes the editor and loads the saved version."
            }
            throw EditableSource.Failure.stale
        }
    }

    @MainActor
    func saveMedia(_ action: MediaAssetAction, original: MediaDocument) async {
        guard !mediaBusy, let directory = mediaDirectory else { return }
        let stale = "The document changed. No result was applied. Try again with the current version."
        guard media == original else {
            contentError = stale
            return
        }
        let expected = revision
        let editor = inspecting
        let owner = path
        contentError = nil
        switch action {
        case .freeze: mediaProgress = "Freezing…"
        case .flatten: mediaProgress = "Flattening…"
        case .importSource: mediaProgress = "Importing…"
        case .storePictures: mediaProgress = "Saving pictures…"
        }
        defer { mediaProgress = nil }
        do {
            #if os(WASI)
            let asset = try await BrowserProjectHost.publication(action, document: original, folder: directory)
            #else
            let job = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try MediaPublication(action, document: original, folder: directory)
            }
            let asset = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            #endif
            try Task.checkCancellation()
            guard owner == path, inspecting == editor else { return }
            guard expected == revision, media == original else {
                contentError = stale
                return
            }
            try await publishMedia(asset.document.swiftSource(), revision: expected, asset: asset)
            if case .importSource = action {
                recentImport = ProjectMediaImport(asset, action: action, sourcePath: owner)
            }
        } catch {
            if !Task.isCancelled, inspecting == editor, path == owner {
                if expected != revision || media != original {
                    contentError = stale
                } else if contentError == nil {
                    contentError = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    func editMedia(_ edited: MediaDocument, original: MediaDocument) async {
        guard media == original, edited != original else { return }
        if edited.hasNewPictures {
            guard mediaDirectory != nil else {
                contentError = "Add a Resources folder to the target before importing pictures."
                return
            }
            await saveMedia(.storePictures(edited), original: original)
            return
        }
        do {
            if case .spreadsheet(let book) = edited {
                let sheet = try WorkbookEdit(book)
                try await publishMedia(sheet.source, revision: revision, sheet: sheet)
                return
            }
            try await publishMedia(edited.swiftSource(), revision: revision)
        } catch { contentError = error.localizedDescription }
    }

    @MainActor
    func editStudio(_ edited: StudioDocument, original: StudioDocument) async {
        guard let content, studio == original, let change = edited.change else { return }
        if let site {
            await editContent(change.edit, site: site.id, field: change.field)
            return
        }
        do {
            guard let previous = content.files[selected] else { throw EditableSource.Failure.stale }
            let updated = try edited.replacing(in: previous)
            try await replaceContent(content, slot: selected, value: updated, redo: false)
        } catch { contentError = error.localizedDescription }
    }

    @MainActor
    func editDesign(_ next: DesignDocument.Model, from original: DesignDocument, revision expected: UUID) async {
        do {
            guard design == original, revision == expected, let content, !writingContent else {
                throw EditableSource.Failure.stale
            }
            guard let change = try original.rewrite(next, index: content.index, configuration: content.configuration,
                                                    sources: content.modelSources) else { return }
            guard paths[selected] == change.path else { throw EditableSource.Failure.stale }
            try await replaceContent(content, slot: selected, value: change.source, redo: false)
        } catch { contentError = error.localizedDescription }
    }

    @MainActor
    func editContent(_ edit: EditableSource.Edit, site: String, field: String) async {
        guard let content, inspecting == site else { return }
        do {
            let change = try content.index.rewrite(edit, site: site, field: field, sources: content.modelSources)
            guard let slot = paths.firstIndex(of: change.path) else { throw EditableSource.Failure.stale }
            try await replaceContent(content, slot: slot, value: change.source, redo: false)
        } catch { contentError = error.localizedDescription }
    }

    @MainActor
    func applyGuest(_ guest: WasmEditorSession, reply: Data, opening: UUID, originalRevision: UUID) async throws {
        try Task.checkCancellation()
        guard guestOpening == opening, revision == originalRevision, saved, !writingContent,
              let content, inspecting == guest.siteID, guestEditor?.id == guest.registrationID,
              site?.path == path else { throw EditableSource.Failure.stale }
        let change = try guest.rewrite(reply, sources: content.modelSources)
        guard change.path == path else { throw EditableSource.Failure.stale }
        try await replaceContent(content, slot: selected, value: change.source, redo: false)
    }

    @MainActor
    func undoContent() async {
        guard let content, let undo = content.undo else { return }
        do { try await replaceContent(content, slot: undo.slot, value: undo.value, redo: !undo.redo) }
        catch { contentError = error.localizedDescription }
    }

    /// A workbook contains no file references. When saving an edit, the
    /// validated model and its exact Swift source are already available.
    /// Opening, Undo and external changes still parse the stored source.
    struct WorkbookEdit {
        let source: String
        let book: Spreadsheet

        init(_ book: Spreadsheet) throws {
            source = try book.swiftSource()
            guard source.utf8.count <= 8_388_608 else { throw MediaFailure.limit }
            self.book = book
        }
    }

    @discardableResult @MainActor
    private func replaceContent(_ snapshot: BrowserContent, slot: Int, value: String, redo: Bool,
                                asset: MediaPublication? = nil, sheet: WorkbookEdit? = nil) async throws -> (UUID, MediaDocument?) {
        guard !writingContent, saved, let previous = snapshot.files[slot], snapshot.members.contains(paths[slot])
        else { throw EditableSource.Failure.stale }
        if previous.utf8.elementsEqual(value.utf8) { return (revision, media) }
        opening = nil
        indexing?.cancel()
        writingContent = true
        defer { writingContent = false }
        var checked = snapshot.files
        for resource in snapshot.resources { checked[resource.slot] = resource.encoded }
        if asset == nil, value.utf8.count > previous.utf8.count {
            checked = try await projectedSources(checked, edit: (slot, value))
        }
        var files = snapshot.files
        files[slot] = value
        var next = BrowserContent(configuration: snapshot.configuration, files: files, paths: paths, members: snapshot.members)
        next.undo = (slot, previous, redo)
        // Retain only the inputs needed for this edit and its one-step undo.
        if let media, asset != nil {
            next.resources = snapshot.resources.filter { media.resourcePaths.contains($0.path) }
        } else {
            next.resources = snapshot.resources
        }
        if let asset {
            for (i, file) in asset.files.enumerated() {
                next.resources.append(.init(slot: paths.count + i, path: file.path, encoded: file.bytes.base64EncodedString()))
            }
        }
        let entry = next.entries.first(where: { $0.id == inspecting })
        let updatedMedia: MediaDocument?
        if let sheet, asset == nil, slot == selected, case .spreadsheet = media,
           entry?.media == .spreadsheet, entry?.path == paths[slot], sheet.source.utf8.elementsEqual(value.utf8) {
            updatedMedia = .spreadsheet(sheet.book)
        } else {
            updatedMedia = try entry.flatMap { media == nil ? nil : try next.resolve(next.recipe($0)) }
        }
        if let asset {
            try await publish(asset.files.map { ($0.path, $0.bytes) }, checked: checked, edit: (slot, value))
        } else {
            let base = BrowserRevision(count: paths.count, expected: checked)
            guard try await sources.replaceChecked(id, slot, base, value) else { throw EditableSource.Failure.stale }
        }
        if slot == selected {
            original = value
            text = value
        }
        content = next
        if let entry {
            if studio != nil { studio = next.studio(entry) }
            media = updatedMedia
        } else {
            inspecting = nil
        }
        revision = UUID()
        contentError = nil
        return (revision, media)
    }
}

/// One bounded index for the package's Swift sources. Keep the
/// manifest bytes in the transaction even when an edit touches only a model.
struct BrowserContent {
    func guestEditors(for siteID: String) -> [GuestEditorCatalog.Entry] {
        guard let site = index.sites.first(where: { $0.id == siteID }) else { return [] }
        return GuestEditorCatalog(configuration: configuration).matching(site)
    }

    struct Entry: Identifiable, Sendable {
        let id: String
        let path: String
        let name: String
        let modelType: String
        let line: Int
        /// Nil for @Editable models. Literal scene identifiers are file-local.
        let geometry: String?
        let hasStudio: Bool
        var design: EditorRegistration? = nil
        var media: EditorRegistration? = nil
        var declaration: StudioDocument.EditorLocation? = nil

        var editor: String { design?.name ?? media.map { $0.name + " Editor" } ?? (hasStudio ? "3D Studio" : "Inspector") }
        var symbol: String { design?.symbol ?? media?.symbol ?? (hasStudio ? "square.stack.3d.up" : "slider.horizontal.3") }

        func line(in file: String) -> Int? {
            if let declaration, declaration.path == file { return declaration.line }
            return path == file ? line : nil
        }
    }

    func entries(in file: String) -> [Entry] {
        entries.filter { $0.line(in: file) != nil }.sorted { ($0.line(in: file) ?? 0) < ($1.line(in: file) ?? 0) }
    }

    static func displayName(_ name: String) -> String {
        var title = ""
        for c in name {
            if c.isUppercase && title.last?.isLowercase == true { title.append(" ") }
            title.append(c == "-" || c == "_" ? " " : c)
        }
        return title
    }

    let entries: [Entry]
    let previews: [String: [BrowserProgram.PreviewLocation]]
    let configuration: EditorConfiguration
    let files: [Int: String]
    fileprivate let sources: [String: String]
    let modelSources: [String: String]
    let members: Set<String>
    let index: EditableSource
    var undo: (slot: Int, value: String, redo: Bool)?
    struct Resource: Equatable {
        let slot: Int
        let path: String
        let encoded: String
    }
    var resources = [Resource]()

    init(configuration: EditorConfiguration, files: [Int: String], paths: [String], members: Set<String>) {
        self.configuration = configuration
        self.files = files
        self.members = members
        sources = Dictionary(uniqueKeysWithValues: files.compactMap { slot, value in
            members.contains(paths[slot]) ? (paths[slot], value) : nil
        })
        // Recognize the header only here. Decoding and rendering every embedded
        // asset on each source keystroke would block the browser's UI thread.
        var recipes = [Entry]()
        var geometrySources = [String: String]()
        var previewLocations = [String: [BrowserProgram.PreviewLocation]]()
        var modelSources = [String: String]()
        for path in sources.keys.sorted() {
            guard let text = sources[path] else { continue }
            guard let header = Self.mediaHeader(text) else {
                let locations = BrowserProgram.previewLocations(text)
                if !locations.isEmpty { previewLocations[path] = locations }
                if configuration.editors.contains(.studio) { geometrySources[path] = text }
                if text.contains("@Editable") || text.contains("#Editor") { modelSources[path] = text }
                continue
            }
            if configuration.editors.contains(header.editor) {
                let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                recipes.append(Entry(id: "recipe:" + path, path: path, name: Self.displayName(name), modelType: header.editor.name,
                                     line: header.line, geometry: nil, hasStudio: false, media: header.editor))
            }
        }
        self.previews = previewLocations
        self.modelSources = modelSources
        let index = EditableSource(sources: modelSources)
        self.index = index
        let studioEnabled = configuration.editors.contains(.studio)
        var found = recipes + index.sites.map { site in
            Entry(id: site.id, path: site.path, name: site.name, modelType: site.modelType, line: site.line,
                  geometry: nil, hasStudio: studioEnabled && StudioDocument(index: index, siteID: site.id) != nil,
                  design: DesignDocument.registration(for: site, in: configuration))
        }
        if studioEnabled {
            let locations = StudioDocument.editorLocations(in: geometrySources)
            for path in geometrySources.keys.sorted() where found.count < 4_096 {
                guard let source = geometrySources[path] else { continue }
                let sites = StudioDocument.sites(in: source)
                let scenes = Dictionary(grouping: sites, by: \.scene)
                let name = Self.displayName(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
                for (ordinal, scene) in scenes.keys.sorted().enumerated() where found.count < 4_096 {
                    guard let objects = scenes[scene], let focus = objects.first(where: { $0.shape != "box" }) ?? objects.first
                    else { continue }
                    let declaration = locations[path]?[focus.id]
                    let title = declaration?.title ?? (ordinal == 0 ? name : "\(name) · \(focus.name)")
                    found.append(Entry(id: "geometry:\(path.utf8.count):\(path):\(focus.id)", path: path,
                                       name: title, modelType: focus.shape, line: focus.line,
                                       geometry: focus.id, hasStudio: true, declaration: declaration))
                }
            }
        }
        entries = found.sorted { ($0.path, $0.line) < ($1.path, $1.line) }
    }

    private static func mediaHeader(_ source: String) -> (editor: EditorRegistration, line: Int)? {
        var text = source[...]
        for token in ["import ShakerEditor", "import ShakerMedia"] {
            text = text.drop(while: \.isWhitespace)
            guard text.hasPrefix(token) else { return nil }
            text = text.dropFirst(token.count)
        }
        text = text.drop(while: \.isWhitespace)
        let line = 1 + source[..<text.startIndex].filter(\.isNewline).count
        if text.hasPrefix("#Editor(\"Image\")") { return (.image, line) }
        if text.hasPrefix("#Editor(\"Audio\")") { return (.audio, line) }
        if text.hasPrefix("#Editor(\"Deck\")") { return (.deck, line) }
        if text.hasPrefix("#Editor(\"Document\")") { return (.document, line) }
        if text.hasPrefix("#Editor(\"Spreadsheet\")") { return (.spreadsheet, line) }
        return nil
    }

    func recipe(_ entry: Entry) throws -> MediaDocument? {
        guard entry.media != nil, let source = sources[entry.path] else { return nil }
        return try MediaDocument(swiftSource: source)
    }

    func resolve(_ recipe: MediaDocument?) throws -> MediaDocument? {
        try recipe?.resolving { path in
            guard let resource = resources.first(where: { $0.path.utf8.elementsEqual(path.utf8) })
            else { throw MediaFailure.missingResource }
            guard resource.encoded.utf8.count <= ((MediaDocument.resourceByteLimit + 2) / 3) * 4,
                  let bytes = Data(base64Encoded: resource.encoded) else { throw MediaFailure.limit }
            return bytes
        }
    }

    func studio(_ entry: Entry) -> StudioDocument? {
        guard entry.hasStudio else { return nil }
        if let geometry = entry.geometry, let source = sources[entry.path] {
            let editable = StudioDocument(source: source, siteID: geometry)
            // Captures are read-only context. Always derive write locations
            // from Swift, including after an edit invalidates a saved pose.
            guard let editable, let declaration = entry.declaration,
                  let resource = resources.first, resource.path.utf8.elementsEqual(declaration.companionPath.utf8),
                  resource.encoded.utf8.count <= ((StudioDocument.companionByteLimit + 2) / 3) * 4,
                  let data = Data(base64Encoded: resource.encoded),
                  let projected = try? editable.loadingCompanion(data, for: declaration, in: sources)
            else { return editable }
            return projected
        }
        return StudioDocument(index: index, siteID: entry.id)
    }

    func matches(_ next: [Int: String]) -> Bool {
        next.count == files.count && files.allSatisfy { next[$0.key]?.utf8.elementsEqual($0.value.utf8) == true }
    }
}
#endif
