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
        case invalid, empty, large, encoding, storage

        var errorDescription: String? {
            switch self {
            case .invalid: "Choose one folder with distinct, relative Swift file paths."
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

/// An editable browser copy. The names supplied by the picker are display
/// metadata only. The virtual filesystem sees an app-generated ID and slots,
/// so even a source named App.swift cannot become a template or a launch hook.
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
    private let directory: URL
    private let paths: [String]
    private(set) var selected = 0
    private(set) var text: String?
    private(set) var error: String?
    private var needsSave = false

    var path: String { paths.indices.contains(selected) ? paths[selected] : "" }

    /// A fresh UUID on every explicit import keeps even two folders of the
    /// same name separate, including their runs' files and preferences.
    @MainActor
    static func copy(_ selection: BrowserSelection, in root: URL,
                     read: (Int) async throws -> Data) async throws -> BrowserFolder {
        let id = "folder-" + UUID().uuidString
        let directory = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            for (slot, file) in selection.sources.enumerated() {
                let data = try await read(file.index)
                guard data.count == file.size, !data.contains(0), String(data: data, encoding: .utf8) != nil
                else { throw BrowserSelection.Failure.encoding }
                try data.write(to: directory.appendingPathComponent("\(slot).swift"))
            }
            try JSONEncoder().encode(selection.sources.map(\.path))
                .write(to: directory.appendingPathComponent("paths.json"))
            guard let copy = restore(id: id, in: root), !copy.items.isEmpty else { throw BrowserSelection.Failure.storage }
            return copy
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    static func restore(id: String, in root: URL) -> BrowserFolder? {
        guard id.hasPrefix("folder-"), UUID(uuidString: String(id.dropFirst(7))) != nil else { return nil }
        return BrowserFolder(id: id, directory: root.appendingPathComponent(id, isDirectory: true))
    }

    private init(id: String, directory: URL) {
        self.id = id
        self.directory = directory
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
            let last = try? String(contentsOf: directory.appendingPathComponent("selected"), encoding: .utf8)
            selected = last.flatMap(Int.init).flatMap { paths.indices.contains($0) ? $0 : nil }
                ?? paths.firstIndex(of: "Package.swift") ?? 0
        } catch {
            paths = []
            items = []
            self.error = "This browser copy is incomplete. Reopen the original folder to create another copy."
        }
    }

    private func file(_ slot: Int) -> URL { directory.appendingPathComponent("\(slot).swift") }

    @discardableResult
    func select(_ slot: Int) -> Bool {
        guard paths.indices.contains(slot), !needsSave || save() else { return false }
        do {
            let next = try String(contentsOf: file(slot), encoding: .utf8)
            try Data(String(slot).utf8).write(to: directory.appendingPathComponent("selected"))
            selected = slot
            text = next
            error = nil
            return true
        } catch {
            self.error = "Couldn’t open \(paths[slot]) in this browser copy."
            return false
        }
    }

    func edit(_ value: String, slot: Int) {
        guard slot == selected, text != nil else { return }
        text = value
        needsSave = true
        _ = save()
    }

    private func save() -> Bool {
        guard let text else { return false }
        do {
            try Data(text.utf8).write(to: file(selected))
            needsSave = false
            error = nil
            return true
        } catch {
            self.error = "Your edits are still here. Check browser storage and retry before switching files."
            return false
        }
    }

    /// A file run is independent of SwiftPM. Never offer a manifest (even
    /// a versioned one in a nested package), a library, or a guessed product.
    var application: String? {
        guard let text, let name = path.split(separator: "/").last?.lowercased(),
              name != "package.swift", !name.hasPrefix("package@"), !needsSave else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains(where: { $0 == "@main" || $0.hasPrefix("@main ") }),
              lines.contains("import SwiftUI") else { return nil }
        return lines.contains("import Isomer") ? text : "import Isomer\n" + text
    }
}
#endif
