#if os(WASI) || SHAKER_BROWSER_FOLDER_TESTS
import Foundation
import Observation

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
    }

    enum Failure: LocalizedError {
        case invalid, invalidName, empty, large, encoding, storage

        var errorDescription: String? {
            switch self {
            case .invalid: "Choose one folder with distinct, relative Swift file paths."
            case .invalidName: "Choose a shorter project name without quotes, slashes or line breaks."
            case .empty: "This folder has no Swift files. Choose a Swift package or a folder of Swift sources."
            case .large: "Choose a smaller folder. A browser copy can contain 2,048 Swift files up to 16 MiB in total."
            case .encoding: "A Swift file changed during import or contains invalid UTF-8. Check the original and try again."
            case .storage: "Couldn’t save the browser copy. Check the storage available to this site."
            }
        }
    }

    let title: String
    let sources: [Source]

    init(_ entries: [Entry]) throws {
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
            guard Self.includes(relative) else { continue }
            let path = relative.joined(separator: "/")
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

    fileprivate static func includes(_ path: ArraySlice<String>) -> Bool {
        guard path.last?.lowercased().hasSuffix(".swift") == true else { return false }
        return path.allSatisfy {
            !$0.hasPrefix(".") && !$0.hasPrefix("bazel-")
                && !["build", "DerivedData", "node_modules"].contains($0)
        }
    }
}

/// Source bytes have one home across tabs. Replacing them requires checking
/// the last saved text and writing the new value in a single transaction.
struct BrowserSources: Sendable {
    let create: @MainActor @Sendable (String, [String]) async throws -> Void
    let readMany: @MainActor @Sendable (String, [Int]) async throws -> [String]
    let replace: @MainActor @Sendable (String, Int, String, String) async throws -> Bool
    let remove: @MainActor @Sendable (String) async throws -> Void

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
            guard let name = parts.last, BrowserSelection.includes(parts[...]) else { throw BrowserSelection.Failure.invalid }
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
            let manifest = files.filter { $0.id == "Package.swift" }
            let directories = folders.keys.sorted().map { name in
                let id = prefix + name + "/"
                return Item(id: id, name: name, children: folders[name]?.items(prefix: id), slot: nil)
            }
            return manifest + directories + files.filter { $0.id != "Package.swift" }
        }
    }

    let id: String
    let items: [Item]
    private(set) var isOrbitStarter = false
    private let directory: URL
    private let sources: BrowserSources
    let paths: [String]
    @ObservationIgnored lazy var quickOpen = ProjectQuickOpen(paths: paths)
    private(set) var package: PackageSummary?
    private(set) var product = ""
    private(set) var manifest: String?
    private(set) var revision = UUID()
    var reveal = UUID()
    private var preferredProduct = ""
    private(set) var selected = 0
    private(set) var text: String?
    private(set) var error: String?
    private(set) var conflict = false
    private var original: String?
    private var needsSave = false
    var saved: Bool { !needsSave && text != nil }
    @ObservationIgnored private var opening: UUID?
    @ObservationIgnored private var saving: Task<Bool, Never>?

    var path: String { paths.indices.contains(selected) ? paths[selected] : "" }

    /// New projects use the same editor and storage as a picked folder.
    /// The display name is a manifest literal, never a path or module name.
    @MainActor
    static func create(named name: String, source: String, in root: URL,
                       sources: BrowserSources) async throws -> BrowserFolder {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 255,
              !name.utf8.contains(where: { $0 == 34 || $0 == 47 || $0 == 92 }),
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw BrowserSelection.Failure.invalidName
        }
        let manifest = """
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.executable(name: "MyApp", targets: ["MyApp"])],
            targets: [.executableTarget(name: "MyApp")]
        )

        """
        let app = "Sources/MyApp/App.swift"
        let selection = try BrowserSelection([
            .init(path: "Project/Package.swift", size: manifest.utf8.count),
            .init(path: "Project/" + app, size: source.utf8.count),
        ])
        return try await copy(selection, in: root, sources: sources, initialFile: app) { index in
            Data((index == 0 ? manifest : source).utf8)
        }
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
                let data = try await read(file.index)
                guard data.count == file.size, !data.contains(0), let source = String(data: data, encoding: .utf8)
                else { throw BrowserSelection.Failure.encoding }
                files.append(source)
            }
            let copy = try indexed(id: id, paths: selection.sources.map(\.path), initialFile: initialFile,
                                   in: root, sources: sources)
            do { try await sources.create(id, files) }
            catch { throw BrowserSelection.Failure.storage }
            return copy
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// A second tab may share the same sources with a different home
    /// snapshot. Restore the original slot order, even across app updates.
    static func orbitStarter(id: String, paths: [String], initialFile: String,
                             in root: URL, sources: BrowserSources) throws -> BrowserFolder {
        guard isFolderID(id) else { throw BrowserSelection.Failure.invalid }
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = try indexed(id: id, paths: paths, initialFile: initialFile, in: root, sources: sources)
        folder.isOrbitStarter = true
        return folder
    }

    /// A displaced draft remains available in this tab until it closes.
    func retireOrbitStarter() { isOrbitStarter = false }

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
        let orbitStarter: Bool?
    }

    func register(named name: String) throws {
        try JSONEncoder().encode(Receipt(name: name, created: Date(), orbitStarter: isOrbitStarter ? true : nil))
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
            folder.isOrbitStarter = receipt.orbitStarter == true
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
            guard (1...2_048).contains(paths.count), Set(paths).count == paths.count else {
                throw BrowserSelection.Failure.invalid
            }
            let tree = Directory()
            for (slot, path) in paths.enumerated() { try tree.insert(path, at: slot) }
            self.paths = paths
            items = tree.items()
            preferredProduct = (try? String(contentsOf: directory.appendingPathComponent("product"), encoding: .utf8)) ?? ""
            let last = try? String(contentsOf: directory.appendingPathComponent("selected"), encoding: .utf8)
            selected = last.flatMap(Int.init).flatMap { paths.indices.contains($0) ? $0 : nil }
                ?? paths.firstIndex(of: "Package.swift") ?? 0
        } catch {
            paths = []
            items = []
            self.error = "This browser copy is incomplete. Reopen the original folder to create another copy."
        }
    }

    /// Only the root manifest is metadata. Its paths can narrow the copies
    /// already in this folder, never cause a filesystem read or download.
    private func updateManifest(_ source: String) {
        guard manifest?.utf8.elementsEqual(source.utf8) != true else { return }
        manifest = source
        package = source.utf8.count <= 65_536 ? PackageSummary(source: Data(source.utf8)) : nil
        let products = package?.products ?? []
        product = products.first { $0.name == preferredProduct }?.name ?? products.first?.name ?? ""
    }

    @discardableResult
    func chooseProduct(_ name: String) -> Bool {
        guard package?.products.contains(where: { $0.name == name }) == true else { return false }
        do {
            try Data(name.utf8).write(to: directory.appendingPathComponent("product"))
            preferredProduct = name
            product = name
            revision = UUID()
            return true
        } catch {
            self.error = "Couldn’t remember the product in this browser."
            return false
        }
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
    func select(_ slot: Int, discardDraft: Bool = false) async -> Bool {
        guard paths.indices.contains(slot) else { return false }
        let request = UUID()
        opening = request
        if let saving { _ = await saving.value }
        guard opening == request, !needsSave || (discardDraft && slot == selected) else { return false }
        do {
            let root = paths.firstIndex(of: "Package.swift")
            var slots = [slot]
            if let root, root != slot { slots.append(root) }
            let values = try await read(slots)
            guard opening == request else { return false }
            let next = values[0]
            if root != nil, let declaration = values.last { updateManifest(declaration) }
            try Data(String(slot).utf8).write(to: directory.appendingPathComponent("selected"))
            selected = slot
            text = next
            original = next
            error = nil
            needsSave = false
            conflict = false
            revision = UUID()
            return true
        } catch {
            if opening == request { self.error = "Couldn’t open \(paths[slot]) in this browser copy." }
            return false
        }
    }

    @MainActor
    func edit(_ value: String, slot: Int) {
        guard slot == selected, text != nil else { return }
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
                        error = "This file changed in another tab or was removed. Autosave paused. Save a copy of your edits before reloading."
                        return false
                    }
                    original = value
                    needsSave = text?.utf8.elementsEqual(value.utf8) != true
                    if !needsSave && path == "Package.swift" { updateManifest(value) }
                    error = nil
                } catch {
                    self.error = "Your edits are still here. Check browser storage and retry before switching files."
                    return false
                }
            }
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

    func removeSources() {
        Task { @MainActor [sources, id] in try? await sources.remove(id) }
    }

}
#endif
