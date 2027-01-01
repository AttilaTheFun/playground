#if os(WASI) || os(Android) || SHAKER_BROWSER_FOLDER_TESTS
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
    /// One Swift source or a local-only snapshot of the selected modules.
    let source: String
    let targetFiles: [String]
    private var singleSourcePath: String?
    let previewName: String?
    private(set) var libraryModule: String?
    /// A command uses the authored main.swift index or -1 for @main.
    /// Nil means the build is a SwiftUI app, preview or library.
    private(set) var commandMain: Int32?
    private let revision: UUID
    private let inputs: [Int: String]

    @MainActor
    init(_ action: Action, in folder: BrowserFolder) async throws {
        try await folder.syncPaths()
        guard !folder.writingContent, folder.saved, let text = folder.text else { throw Issue.changed }
        revision = folder.revision
        let slot = folder.selected
        var modules: [Module] = []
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
            guard let product = package.products.first(where: { $0.name == name }),
                  product.targets.count == 1, let targetID = product.targets.first,
                  let target = package.targets[targetID],
                  target.kind == (product.kind == .library ? .regular : .executable) else {
                throw Issue("Use SwiftPM for this product. The built-in compiler supports one regular or executable target.")
            }
            if product.kind == .library {
                guard Self.moduleName(targetID) else {
                    throw Issue("Use SwiftPM to build a library with this target name.")
                }
                libraryModule = targetID
            }
            project = folder.id + "-product-" + name
            (inputs, staged, commandMain, modules) = try await Self.target(targetID, in: folder, preview: nil, library: product.kind == .library)
        case .preview(let index):
            let previews = try folder.previews()
            guard previews.indices.contains(index) else { throw Issue.changed }
            previewName = previews[index].name
            project = folder.id + "-preview-\(slot)-\(index)"
            let preview = Self.importingIsomer(previews[index].source)
            if let target = Self.previewTarget(in: folder) {
                (inputs, staged, _, modules) = try await Self.target(target, in: folder, preview: preview)
            } else {
                inputs = [slot: text]
                staged = [(folder.path, preview)]
            }
        }
        if !modules.isEmpty {
            targetFiles = staged.map(\.path)
            let graph = Snapshot(files: staged.map(\.source), modules: modules)
            source = String(decoding: try JSONEncoder().encode(graph), as: UTF8.self)
        } else if staged.count == 1 && libraryModule == nil && commandMain == nil {
            targetFiles = []
            singleSourcePath = staged[0].path
            source = staged[0].source
        } else {
            targetFiles = staged.map(\.path)
            let data = try JSONEncoder().encode(staged.map(\.source))
            source = String(decoding: data, as: UTF8.self)
        }
        guard isCurrent(in: folder) else { throw Issue.changed }
    }

    // A literal Swift module identifier is the only manifest value used in
    // compiler arguments. Paths and options never originate in the package.
    static func moduleName(_ text: String) -> Bool {
        let bytes = text.utf8
        guard (1...128).contains(bytes.count), let first = bytes.first, !(48...57).contains(first) else { return false }
        return bytes.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || (48...57).contains($0) }
    }

    /// Resolve the source's own module independently of the product chosen
    /// for Run. If ownership is ambiguous, keep the preview file isolated.
    private static func previewTarget(in folder: BrowserFolder) -> String? {
        guard let package = folder.package, let owner = package.sourceTarget(containing: folder.path) else { return nil }
        return owner
    }

    struct Snapshot: Codable {
        var files: [String]
        var modules: [Module]
    }

    struct Module: Codable {
        var name: String
        var count: Int
        var resources: [Resource] = []
        var sdk: [String] = []
    }

    struct Resource: Codable {
        var path: String
        var data: String
    }

    /// Preserve private scope, target order and exact diagnostics. The
    /// manifest, selected Swift files and declared resources are read in one
    /// operation and rechecked together before replacing a running build.
    @MainActor
    private static func target(_ id: String, in folder: BrowserFolder, preview: String?, library: Bool = false) async throws
        -> ([Int: String], [(path: String, source: String)], Int32?, [Module]) {
        guard let manifest = folder.manifest, let root = folder.paths.firstIndex(of: "Package.swift"),
              let package = folder.package else { throw Issue.changed }
        guard let order = package.localTargets(requiredBy: id), order.count <= 8 else {
            throw Issue("Use SwiftPM for a missing or circular dependency or for more than eight local targets.")
        }
        let large = Issue("Use SwiftPM to build more than 256 Swift files or 4 MiB of source.")
        let missing = Issue("A declared resource is missing or unsupported. Open a Swift ZIP containing the resources or use SwiftPM.")
        var imports = [[String]]()
        var groups = [[Int]]()
        var resources = [[(Int, String)]]()
        var slots = [root]
        var remaining = 256
        var resourceCount = 0
        for name in order {
            guard let target = package.targets[name] else { throw Issue.changed }
            guard let sdk = package.embeddedImports(of: target) else {
                throw Issue("This target uses dependencies outside the bundled SDK. Export the project and open Package.swift in SwiftPM.")
            }
            imports.append(sdk)
            let members = folder.paths.indices.filter { slot in
                let path = folder.paths[slot]
                return path != "Package.swift" && path != "Editor.swift" && path.lowercased().hasSuffix(".swift")
                    && target.contains(path)
            }
            guard !members.isEmpty else { throw Issue("Target \(name) has no Swift sources in the project.") }
            guard members.allSatisfy({ isSource(folder.paths[$0]) }) else {
                throw Issue("Package manifests cannot be included in an app.")
            }
            remaining -= members.count
            guard remaining >= 0 else { throw large }
            groups.append(members)
            slots += members
            var items: [(Int, String)] = []
            var destinations = Set<String>()
            for resource in target.resources {
                let path = target.path == "." ? resource : target.path + "/" + resource
                let leaf = String(resource.split(separator: "/").last ?? "")
                let before = items.count
                for (slot, file) in folder.paths.enumerated() where file == path || file.hasPrefix(path + "/") {
                    guard BrowserSelection.isResource(file), resourceCount < 128 else { throw missing }
                    let dest = target.copiedResources.contains(resource)
                        ? leaf + String(file.dropFirst(path.count)) : String(file.split(separator: "/").last ?? "")
                    guard destinations.insert(dest).inserted else { throw missing }
                    resourceCount += 1
                    slots.append(slot)
                    items.append((slot, dest))
                }
                guard items.count > before else { throw missing }
            }
            resources.append(items)
        }
        guard Set(slots).count == slots.count else { throw Issue("Two local targets share the same source or resource.") }
        let values = try await folder.read(slots)
        let inputs = Dictionary(uniqueKeysWithValues: zip(slots, values))
        guard values[0].utf8.elementsEqual(manifest.utf8),
              inputs[folder.selected].map({ folder.text?.utf8.elementsEqual($0.utf8) == true }) ?? true
        else { throw Issue.changed }
        let graph = order.count > 1 || resourceCount > 0 || imports.contains { !$0.isEmpty }
        var modules = [Module]()
        var budget = 4 * 1024 * 1024
        var resourceBudget = 2 * 1024 * 1024
        var gui = false
        var annotated = false
        var files: [(String, String)] = []
        for (index, name) in order.enumerated() {
            if graph {
                guard moduleName(name) else { throw Issue("Use SwiftPM for this module name.") }
                var module = Module(name: name, count: groups[index].count, sdk: imports[index])
                for (slot, path) in resources[index] {
                    guard let encoded = inputs[slot], encoded.utf8.count <= ((resourceBudget + 2) / 3) * 4,
                          let bytes = Data(base64Encoded: encoded), bytes.count <= resourceBudget else {
                        throw Issue("Use SwiftPM for more than 2 MiB of resources.")
                    }
                    resourceBudget -= bytes.count
                    module.resources.append(Resource(path: path, data: encoded))
                }
                modules.append(module)
            }
            for slot in groups[index] {
                guard let value = inputs[slot] else { throw Issue.changed }
                budget -= value.utf8.count
                guard budget >= 0 else { throw large }
                let source: String
                if let preview, name == id {
                    source = slot == folder.selected ? preview : try ProjectPreview.declarations(value)
                } else {
                    let app = try ProjectPreview.application(value)
                    switch library || name != id ? .none : ProjectPreview.entry(in: app) {
                    case .app:
                        gui = true
                        source = importingIsomer(app)
                    case .command:
                        annotated = true
                        source = app
                    case .none:
                        source = app
                    }
                }
                files.append((folder.paths[slot], source))
            }
        }
        if preview != nil || library || gui { return (inputs, files, nil, modules) }
        if annotated { return (inputs, files, -1, modules) }
        let candidates = files.indices.suffix(groups.last?.count ?? 0)
        if candidates.count == 1 { return (inputs, files, Int32(candidates.startIndex), modules) }
        let entries = candidates.filter { files[$0].0.split(separator: "/").last == "main.swift" }
        guard entries.count == 1, let entry = entries.first else {
            throw Issue("Use one main.swift or an @main type to launch a command-line target with multiple files.")
        }
        return (inputs, files, Int32(entry), modules)
    }

    /// The worker never receives local paths. Restore the original name
    /// only at the start of a source diagnostic, keeping all other text.
    func diagnostics(_ message: String) -> String {
        return message.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if let singleSourcePath, line.hasPrefix("App.swift:") {
                return singleSourcePath + line.dropFirst("App.swift".count)
            }
            if line.hasPrefix("main.swift:"), let commandMain, targetFiles.indices.contains(Int(commandMain)) {
                return targetFiles[Int(commandMain)] + line.dropFirst("main.swift".count)
            }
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
        try await folder.syncPaths()
        guard !folder.writingContent, isCurrent(in: folder) else { throw Issue.changed }
    }

    static func isSource(_ path: String) -> Bool {
        guard let name = path.split(separator: "/").last?.lowercased() else { return false }
        return path != "Editor.swift" && name.hasSuffix(".swift") && name != "package.swift" && !name.hasPrefix("package@")
    }

    static func hasEntry(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains(where: { $0 == "@main" || $0.hasPrefix("@main ") }) && lines.contains("import SwiftUI")
    }

    static func importingIsomer(_ source: String) -> String {
        let imported = source.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "import Isomer"
        }
        // Swift imports apply throughout a file. Keep every authored line
        // in place so diagnostics and #line still point into the editor.
        return imported ? source : source + "\nimport Isomer\n"
    }

    static func application(_ text: String) throws -> String { importingIsomer(try ProjectPreview.application(text)) }

    struct PreviewLocation: Equatable {
        let index: Int
        let name: String
        let line: Int
    }

    /// Match the preview selector's exact syntax without constructing every
    /// alternate app while typing. Keep the button's original source ordinal.
    static func previewLocations(_ text: String) -> [PreviewLocation] {
        guard text.contains("#Preview"), text.utf8.count <= 4 * 1024 * 1024 else { return [] }
        var scanner = PreviewScanner(text)
        guard let tokens = try? scanner.topLevel(), let blocks = try? scanner.previews(in: tokens),
              blocks.count <= 256 else { return [] }
        var line = 1, cursor = 0
        return blocks.enumerated().map { index, block in
            while cursor < block.range.lowerBound {
                let byte = scanner.bytes[cursor]
                if byte == 10 || (byte == 13 && scanner.bytes[cursor + 1] != 10) { line += 1 }
                cursor += 1
            }
            return PreviewLocation(index: index, name: block.name, line: line)
        }
    }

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
    var canBuildLibrary: Bool {
        guard let package, let roots = package.libraries[product], roots.count == 1,
              let name = roots.first, BrowserProgram.moduleName(name) else { return false }
        return package.canBuildEmbeddedLibrary(product, targetLimit: 8)
    }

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
