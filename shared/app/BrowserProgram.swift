#if os(WASI) || SHAKER_BROWSER_FOLDER_TESTS
import Foundation

/// A user-chosen build and the exact text it read. Product and preview
/// state live under separate guest identifiers, including after relaunch.
struct BrowserProgram {
    enum Action: Equatable {
        case file, product(String), preview(Int)
    }

    struct Issue: Error, CustomStringConvertible {
        let description: String
        init(_ explanation: String) { description = explanation }
        static let changed = Issue("The file or selection changed. Reopen it and try again.")
    }

    let project: String
    /// A single Swift source, or the exact JSON array of sources for one
    /// module. Only the local target compiler accepts the array form.
    let source: String
    let targetFiles: [String]
    let previewName: String?
    private let revision: UUID
    private let inputs: [Int: String]

    @MainActor
    init(_ action: Action, in folder: BrowserFolder) async throws {
        guard folder.saved, let text = folder.text else { throw Issue.changed }
        revision = folder.revision
        let slot = folder.selected
        let staged: [(path: String, source: String)]
        switch action {
        case .file:
            guard folder.canRunFile else { throw Issue("Choose a SwiftUI app with an @main entry point.") }
            previewName = nil
            project = folder.id
            inputs = [slot: text]
            staged = [(folder.path, try Self.application(text))]
        case .product(let name):
            previewName = nil
            guard let package = folder.package, name == folder.product else { throw Issue.changed }
            guard let targetID = package.executableTargets[name], let target = package.targets[targetID],
                  target.kind == .executable else {
                throw Issue("This product is a library. Choose an executable to run.")
            }
            guard target.dependencies.isEmpty, target.productsByPackage.isEmpty, target.resources.isEmpty else {
                throw Issue("This target needs dependencies or resources. Use SwiftPM to run the package.")
            }
            project = folder.id + "-product-" + name
            (inputs, staged) = try await Self.target(name, in: folder, preview: nil)
        case .preview(let index):
            let previews = try folder.previews()
            guard previews.indices.contains(index) else { throw Issue.changed }
            previewName = previews[index].name
            project = folder.id + "-preview-\(slot)-\(index)"
            let preview = Self.importingIsomer(previews[index].source)
            if let package = folder.package, let product = package.products.first(where: { $0.name == folder.product }),
               product.targets.count == 1, let target = package.targets[product.targets[0]],
               target.dependencies.isEmpty, target.productsByPackage.isEmpty, target.resources.isEmpty,
               package.sourcePaths(for: product.name, in: folder.paths).contains(folder.path) {
                (inputs, staged) = try await Self.target(product.name, in: folder, preview: preview)
            } else {
                inputs = [slot: text]
                staged = [(folder.path, preview)]
            }
        }
        if staged.count == 1 {
            targetFiles = []
            source = staged[0].source
        } else {
            targetFiles = staged.map(\.path)
            let data = try JSONEncoder().encode(staged.map(\.source))
            source = String(decoding: data, as: UTF8.self)
        }
        guard isCurrent(in: folder) else { throw Issue.changed }
    }

    /// Preserve file-private scope and the target's declared source set.
    /// Other products, tests and neighboring targets are never gathered.
    @MainActor
    private static func target(_ name: String, in folder: BrowserFolder, preview: String?) async throws
        -> ([Int: String], [(path: String, source: String)]) {
        guard let manifest = folder.manifest, let root = folder.paths.firstIndex(of: "Package.swift"),
              let package = folder.package else { throw Issue.changed }
        let members = Set(package.sourcePaths(for: name, in: folder.paths))
        guard !members.isEmpty else { throw Issue("This product has no Swift sources in the browser copy.") }
        guard members.allSatisfy(isSource) else { throw Issue("Package manifests cannot be included in an app.") }
        let large = Issue("Use SwiftPM to build targets larger than 256 Swift files or 4 MiB.")
        guard members.count <= 256 else { throw large }
        let slots = [root] + folder.paths.indices.filter { members.contains(folder.paths[$0]) }
        let values = try await folder.read(slots)
        let inputs = Dictionary(uniqueKeysWithValues: zip(slots, values))
        guard values[0].utf8.elementsEqual(manifest.utf8),
              inputs[folder.selected].map({ folder.text?.utf8.elementsEqual($0.utf8) == true }) ?? true
        else { throw Issue.changed }
        var budget = 4 * 1024 * 1024
        var main = false
        var files: [(String, String)] = []
        for (slot, value) in zip(slots, values).dropFirst() {
            budget -= value.utf8.count
            guard budget >= 0 else { throw large }
            let source: String
            if let preview {
                source = slot == folder.selected ? preview : try ProjectPreview.declarations(value)
            } else {
                let app = try ProjectPreview.application(value)
                if hasEntry(app) {
                    main = true
                    source = importingIsomer(app)
                } else {
                    source = app
                }
            }
            files.append((folder.paths[slot], source))
        }
        guard preview != nil || main else { throw Issue("This target needs a SwiftUI app with an @main entry point.") }
        return (inputs, files)
    }

    /// The worker never receives local paths. Restore the original name
    /// only at the start of a source diagnostic, keeping all other text.
    func diagnostics(_ message: String) -> String {
        guard !targetFiles.isEmpty else { return message }
        return message.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix("File"), let colon = line.firstIndex(of: ":"),
                  let number = Int(line[..<colon].dropFirst(4).dropLast(6)), targetFiles.indices.contains(number),
                  line[..<colon] == "File\(number).swift" else { return String(line) }
            return targetFiles[number] + line[colon...]
        }.joined(separator: "\n")
    }

    func isCurrent(in folder: BrowserFolder) -> Bool { folder.revision == revision && folder.saved }

    /// The current tab can stay unchanged while a different tab saves.
    /// Recheck each recorded input after compilation and before launch.
    @MainActor
    func validate(in folder: BrowserFolder) async throws {
        let slots = inputs.keys.sorted()
        let values = try await folder.read(slots)
        for (slot, current) in zip(slots, values) {
            guard inputs[slot]?.utf8.elementsEqual(current.utf8) == true else { throw Issue.changed }
        }
        guard isCurrent(in: folder) else { throw Issue.changed }
    }

    static func isSource(_ path: String) -> Bool {
        guard let name = path.split(separator: "/").last?.lowercased() else { return false }
        return name != "package.swift" && !name.hasPrefix("package@")
    }

    static func hasEntry(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains(where: { $0 == "@main" || $0.hasPrefix("@main ") }) && lines.contains("import SwiftUI")
    }

    static func importingIsomer(_ source: String) -> String {
        let imported = source.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "import Isomer"
        }
        return imported ? source : "import Isomer\n" + source
    }

    static func application(_ text: String) throws -> String { importingIsomer(try ProjectPreview.application(text)) }

    static func previews(_ text: String) throws -> [ProjectPreview] {
        let previews = try ProjectPreview.previews(text)
        guard !previews.isEmpty else {
            throw Issue("Add a file-level #Preview { MyView() } to preview this file.")
        }
        return previews
    }
}

/// Existing App.swift projects retain their original guest and cache key
/// for Run. Only the selected preview gets a different entry point and ID.
struct BrowserSavedProgram {
    let project: String
    let source: String
    let previewName: String?

    init(project id: String, source text: String, preview: Int?) throws {
        guard !id.hasPrefix("folder-") else { throw BrowserProgram.Issue.changed }
        if let preview {
            let choices = try BrowserProgram.previews(text)
            guard choices.indices.contains(preview) else { throw BrowserProgram.Issue.changed }
            previewName = choices[preview].name
            source = BrowserProgram.importingIsomer(choices[preview].source)
            project = id + "-preview-\(preview)"
        } else {
            previewName = nil
            source = try ProjectPreview.application(text)
            project = id
        }
    }
}

extension BrowserFolder {
    var canRunFile: Bool {
        saved && BrowserProgram.isSource(path) && text.map(BrowserProgram.hasEntry) == true
    }

    var canPreview: Bool {
        saved && BrowserProgram.isSource(path) && text?.contains("#Preview") == true
    }

    func previews() throws -> [ProjectPreview] {
        guard canPreview, let text else { throw BrowserProgram.Issue.changed }
        return try BrowserProgram.previews(text)
    }
}
#endif
