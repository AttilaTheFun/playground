import Foundation

extension SwiftPackageFolder {
    /// Resolve membership directly, never through a product's transitive
    /// source list. Several executables can use the same library target.
    func previewTarget(containing path: String) throws -> (name: String, modules: [ProjectProgram.Module]) {
        guard let summary, !hasDraft("Package.swift"),
              paths.contains(where: { $0.utf8.elementsEqual(path.utf8) }),
              let name = summary.sourceTarget(containing: path) else {
            throw ProjectProgram.Issue.previewTarget
        }
        return (name, try programModules(endingAt: name))
    }

    /// Use exactly the same graph and resource rules for Run and #Preview.
    func programModules(endingAt name: String) throws -> [ProjectProgram.Module] {
        try programModules(roots: [name])
    }

    /// Several targets can contribute to a single library product. Resolve
    /// overlapping closures once, charging them to one staging budget.
    func programModules(roots: [String]) throws -> [ProjectProgram.Module] {
        guard let summary, !hasDraft("Package.swift") else { throw ProjectProgram.Issue.changed }
        guard !roots.isEmpty, roots.count <= 17 else { throw ProjectProgram.Issue.multipleModules }
        var names = [String]()
        var inserted = Set<String>()
        for root in roots {
            guard let closure = summary.localTargets(requiredBy: root) else { throw ProjectProgram.Issue.multipleModules }
            for name in closure where inserted.insert(name).inserted {
                guard names.count < 17 else { throw ProjectProgram.Issue.tooLarge }
                names.append(name)
            }
        }
        var seen = Set<String>()
        var remaining = 128
        let modules = try names.map { id in
            guard let target = summary.targets[id] else { throw ProjectProgram.Issue.changed }
            guard summary.embeddedImports(of: target) != nil
            else { throw ProjectProgram.Issue.unsupportedDependency }
            let sources = paths.filter { $0 != "Package.swift" && $0 != "Editor.swift" && target.contains($0) }
            guard !sources.isEmpty else { throw ProjectProgram.Issue.missingSource }
            guard sources.allSatisfy({ seen.insert($0).inserted }) else { throw ProjectProgram.Issue.previewTarget }
            let resources = try PreviewResource.resolve(target, in: self, remaining: &remaining, seen: &seen)
            return ProjectProgram.Module(name: id, sources: sources, resources: resources)
        }
        return modules
    }

    /// A restored file can be anywhere in the package. A new selection
    /// starts in the chosen product, even when another product sorts first.
    public func openingSource(for product: String, restoring previous: String? = nil) -> String? {
        if let previous, let path = paths.first(where: { $0.utf8.elementsEqual(previous.utf8) }) {
            return path
        }
        let entry = summary?.openingSource(for: product, in: paths) { path, limit in
            guard let data = try? ProjectExport.read(path, in: directory, limit: limit) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        return entry ?? paths.first { $0 == "Package.swift" } ?? paths.first
    }
}

/// The editor reads a literal target declaration and stages only its Swift
/// sources. There is no shell, SwiftPM resolution or manifest evaluation.
public struct ProjectProgram: Sendable {
    /// Sources of one local library. Modules are never flattened into the
    /// preview target, so imports and access control keep their meaning.
    public struct Module: Sendable, Equatable {
        public let name: String
        public let sources: [String]
        let resources: [PreviewResource]
        var inputs: [String] { sources + resources.map(\.path) }
    }
    public enum Issue: Error, LocalizedError, Equatable {
        case unavailable, library, unsupportedDependency, multipleModules, resources, changed, tooLarge, missingSource
        case previewTarget, commandTarget
        public var errorDescription: String? {
            switch self {
            case .unavailable: "Choose an executable declared in Package.swift."
            case .commandTarget: "Use one main.swift or an @main type to launch a command with several source files."
            case .previewTarget: "Choose a Swift source belonging to one library or executable target in Package.swift."
            case .library: "This product is a library. Run an executable that uses it."
            case .unsupportedDependency:
                "This target uses a dependency outside the embedded SDK. Use SwiftPM to build it with its dependencies."
            case .multipleModules:
                "Check the target dependencies in Package.swift. Use SwiftPM for this target graph."
            case .resources: "A declared resource is missing or unsupported. Refresh the files or use SwiftPM to build the bundle."
            case .changed: "The package or its source changed. Refresh the files and try again."
            case .tooLarge: "This product is too large to build in the editor. Use SwiftPM to run it."
            case .missingSource: "This product has no buildable Swift sources."
            }
        }
    }

    public let product: String
    public let sources: [String: Data]
    public let libraries: [Module]
    public let inputPaths: [String]
    private let bundles: [PreviewBundle]
    public var resourceAccessors: [String: String] {
        Dictionary(uniqueKeysWithValues: bundles.enumerated().map { ($1.module, $1.source(index: $0)) })
    }
    /// Commands read a private in-memory file system. Index only bundles
    /// with resources, in the same order as the generated accessors.
    public var commandResources: [[String: Data]] { bundles.map(\.files) }
    public var commandAccessors: [String: String] {
        Dictionary(uniqueKeysWithValues: bundles.enumerated().map {
            ($1.module, ResourceAccessor.source(files: $1.files, index: $0, command: true))
        })
    }

    public enum Output: Equatable, Sendable {
        case application, library
        /// An annotated entry has no top-level source file.
        case command(main: String?)
    }

    /// Select an ABI from the entry target. A local library's imports,
    /// strings, preview or @main declaration cannot select the UI.
    public func output() throws -> Output {
        if isLibrary { return .library }
        if previewPath != nil || folder == nil { return .application }
        let companions = Set(libraries.flatMap(\.sources))
        let paths = sources.keys.filter { !companions.contains($0) }
        var annotated = false
        for path in paths {
            try Task.checkCancellation()
            guard let data = sources[path] else { throw Issue.changed }
            let code = try ProjectPreview.application(String(decoding: data, as: UTF8.self))
            switch ProjectPreview.entry(in: code) {
            case .app: return .application
            case .command: annotated = true
            case .none: break
            }
        }
        if annotated { return .command(main: nil) }
        if paths.count == 1 { return .command(main: paths.first) }
        let entries = paths.filter { $0.split(separator: "/").last == "main.swift" }
        guard entries.count == 1, let path = entries.first else { throw Issue.commandTarget }
        return .command(main: path)
    }

    /// An executable product may publish its main target under another name.
    public let entryModule: String
    public let isLibrary: Bool
    private let folder: SwiftPackageFolder?
    private let file: ProjectFile?
    private let previewPath: String?

    public init(package: SwiftPackageFolder?, product: String, file: ProjectFile?) throws {
        try self.init(package: package, product: product, file: file, previewPath: nil)
    }

    /// Build the selected library's modules without inventing an app entry
    /// point. Run and Preview continue to have separate selection rules.
    public init(package: SwiftPackageFolder, building library: String, file: ProjectFile? = nil) throws {
        try self.init(package: package, product: library, file: file, previewPath: nil, isLibrary: true)
    }

    /// Build a snapshot of the module that owns this source. Preview never
    /// selects a Run product or substitutes a bundled executable.
    public init(package: SwiftPackageFolder?, previewing path: String, file: ProjectFile) throws {
        guard file.isPlayerSource, !file.hasUnsavedChanges else { throw Issue.changed }
        if let package {
            guard file.packageDirectory?.identity == package.directory.identity,
                  file.file.path.utf8.elementsEqual(package.root.appendingPathComponent(path).path.utf8)
            else { throw Issue.changed }
        } else if !path.utf8.elementsEqual(file.file.lastPathComponent.utf8) { throw Issue.changed }
        let name: String
        if let package {
            guard package.paths.contains(where: { $0.utf8.elementsEqual(path.utf8) }),
                  let owner = package.summary?.sourceTarget(containing: path) else { throw Issue.previewTarget }
            name = owner
        } else { name = path }
        try self.init(package: package, product: name, file: file, previewPath: path)
    }

    private init(package: SwiftPackageFolder?, product: String, file: ProjectFile?, previewPath: String?,
                 isLibrary: Bool = false) throws {
        self.isLibrary = isLibrary
        self.product = product
        self.folder = package
        self.file = file
        self.previewPath = previewPath
        if let package {
            guard package.unsavedCount == 0, let summary = package.summary,
                  let fresh = try SwiftPackageFolder(opening: package.directory,
                                                     includingResources: package.inventory != nil),
                  fresh.manifestBytes == package.manifestBytes else { throw Issue.changed }
            let roots: [String]
            if isLibrary {
                guard let targets = summary.libraries[product], !targets.isEmpty,
                      targets.allSatisfy({ summary.targets[$0]?.kind == .regular }) else {
                    throw Issue.unavailable
                }
                roots = targets
            } else if let previewPath {
                guard summary.sourceTarget(containing: previewPath) == product,
                      fresh.summary?.sourceTarget(containing: previewPath) == product else { throw Issue.changed }
                roots = [product]
            } else {
                guard let selected = summary.executableTargets[product], summary.targets[selected]?.kind == .executable else {
                    throw summary.libraries[product] != nil ? Issue.library : Issue.unavailable
                }
                roots = [selected]
            }
            let previous = try package.programModules(roots: roots)
            let current = try fresh.programModules(roots: roots)
            guard current == previous,
                  current.flatMap(\.inputs).elementsEqual(previous.flatMap(\.inputs),
                                                         by: { $0.utf8.elementsEqual($1.utf8) }) else { throw Issue.changed }
            guard let entry = current.last else { throw Issue.missingSource }
            entryModule = entry.name
            let paths = current.flatMap(\.sources)
            inputPaths = current.flatMap(\.inputs)
            bundles = try PreviewBundle.read(current, from: fresh.directory)
            libraries = Array(current.dropLast())
            guard !paths.isEmpty else { throw Issue.missingSource }
            guard paths.count <= 256 else { throw Issue.tooLarge }
            var files = [String: Data]()
            var available = 4 * 1_024 * 1_024
            for path in paths {
                try Task.checkCancellation()
                let leaf = (path as NSString).lastPathComponent.lowercased()
                guard leaf != "package.swift", !leaf.hasPrefix("package@swift-") else { throw Issue.unavailable }
                let data = try ProjectExport.read(path, in: fresh.directory, limit: available)
                guard String(data: data, encoding: .utf8) != nil else { throw ProjectError.invalidText }
                if let file, file.file == fresh.root.appendingPathComponent(path), file.original != data {
                    throw Issue.changed
                }
                available -= data.count
                files[path] = data
            }
            sources = files
        } else {
            guard let file, file.isPlayerSource, !file.hasUnsavedChanges else { throw Issue.unavailable }
            guard file.original.count <= 4 * 1_024 * 1_024 else { throw Issue.tooLarge }
            sources = [file.file.lastPathComponent: try ProjectExport.saved(file)]
            inputPaths = [file.file.lastPathComponent]
            bundles = []
            libraries = []
            entryModule = product
        }
    }

    /// Give the compiler one preview host, keeping companion declarations
    /// while removing their app entry points and preview bodies.
    public func previewSources(index: Int) throws -> [String: String] {
        guard let previewPath, let selected = sources[previewPath] else { throw Issue.previewTarget }
        let preview = try ProjectPreview.preview(String(decoding: selected, as: UTF8.self), index: index)
        var result = [previewPath: preview.source]
        for (name, data) in sources where name != previewPath {
            try Task.checkCancellation()
            result[name] = try ProjectPreview.declarations(String(decoding: data, as: UTF8.self))
        }
        return result
    }

    /// A live edit can change only the selected file of the previously
    /// reviewed preview. Reindexing must never silently authorize a new
    /// target, companion source, dependency or resource.
    public func permitsAutomaticPreview(of next: Self) -> Bool {
        guard let previewPath, next.previewPath == previewPath,
              file?.file == next.file?.file,
              folder?.directory.identity == next.folder?.directory.identity,
              folder?.manifestBytes == next.folder?.manifestBytes,
              entryModule == next.entryModule, libraries == next.libraries, bundles == next.bundles,
              inputPaths.elementsEqual(next.inputPaths, by: { $0.utf8.elementsEqual($1.utf8) }),
              sources.count == next.sources.count else { return false }
        return sources.allSatisfy { path, data in path == previewPath || data == next.sources[path] }
    }

    public func validate() throws {
        let current = try Self(package: folder, product: product, file: file, previewPath: previewPath, isLibrary: isLibrary)
        guard current.sources == sources, current.bundles == bundles, current.libraries == libraries,
              current.entryModule == entryModule else { throw Issue.changed }
    }
}
