import Foundation

extension PackageSummary {
    /// Restore an explicit choice while it still exists. A library is
    /// selectable even when the package has no executable.
    public func preferredProduct(_ previous: String) -> String {
        products.first { $0.name == previous }?.name ?? products.first?.name ?? ""
    }
}

extension SwiftPackageFolder {
    /// A restored file can be anywhere in the package. A new selection
    /// starts in the chosen product, even when another product sorts first.
    public func openingSource(for product: String, restoring previous: String? = nil) -> String? {
        if let previous, let path = paths.first(where: { $0.utf8.elementsEqual(previous.utf8) }) {
            return path
        }
        if let summary {
            if ProjectProgram.example(in: self, product: product) == .orbit {
                return "Orbit/Abilities/Gravity.swift"
            }
            let members = summary.sourcePaths(for: product, in: paths)
            for name in ["main.swift", product + "App.swift", product + ".swift"] {
                if let path = members.first(where: { $0 == name || $0.hasSuffix("/" + name) }) { return path }
            }
            if let first = members.first { return first }
        }
        return paths.first { $0 == "Package.swift" } ?? paths.first
    }
}

/// The editor reads a literal target declaration and stages only its Swift
/// sources. There is no shell, SwiftPM resolution or manifest evaluation.
public struct ProjectProgram: Sendable {
    public enum Example: String, Equatable, Sendable {
        case orbit = "Orbit", readingRoom = "ReadingRoom", slalom = "Slalom"
    }

    /// Earlier projects can still play the linked game, but a remix must
    /// account for the complete source of the version its recipient opens.
    public struct EarlierOrbit: LocalizedError, Sendable {
        public init?(in folder: SwiftPackageFolder, product: String) {
            guard let pin = folder.summary?.dependencies.first,
                  !pin.matches(url: OrbitExample.shakerURL, exact: OrbitExample.shakerVersion),
                  ProjectProgram.example(in: folder, product: product) == .orbit else { return nil }
        }

        private var newProject: String {
            #if os(iOS)
            "Projects → + → New Project… → Orbit"
            #else
            "File → New Project… → Orbit"
            #endif
        }

        fileprivate func notice(liveGravity: Bool) -> String {
            let edits = liveGravity ? "Only gravityV1 can update live." : "Gravity.swift edits aren’t applied here."
            return "Built-in Orbit uses newer code. \(edits) For matching source, choose \(newProject)."
        }

        public var errorDescription: String? {
            "Remix links need the current Orbit source. This project uses an earlier version. " +
            "Choose \(newProject) and copy your Gravity.swift changes into the new project."
        }
    }

    /// Only the original target's Swift files belong to a built-in game.
    /// A test or another product changing in the same folder has no effect.
    public struct ExampleEdits: Equatable, Sendable {
        public let paths: [String]
        public let canBuild: Bool
        fileprivate let upgradeNotice: String?

        public var notice: String {
            if let upgradeNotice { return upgradeNotice }
            let first = (paths[0] as NSString).lastPathComponent
            let files = paths.count == 1 ? first : first + " and \(paths.count - 1) more"
            let next = canBuild ? "Choose Run to build your changes." : "Build the package in Xcode or with SwiftPM."
            return "Playing the built-in version. Changes to \(files) aren’t included. \(next)"
        }
    }

    /// Compare the bytes a Run was staged from. The editor may also have
    /// an unsaved draft, which is checked only for the inline preview.
    public func exampleEdits(comparedTo catalog: [String: String], liveGravity: Bool,
                             draft: (path: String, text: String)? = nil) -> ExampleEdits? {
        guard let example else { return nil }
        let prefix = example == .orbit ? "Orbit/" : "Sources/\(example.rawValue)/"
        let expected = catalog.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".swift") }
        let paths = Set(expected).union(sources.keys).filter { path in
            if liveGravity, example == .orbit, path == "Orbit/Abilities/Gravity.swift" { return false }
            guard path.hasPrefix(prefix), let original = catalog[path], let saved = sources[path] else { return true }
            func matches(_ source: String) -> Bool {
                if let draft, draft.path == path { return draft.text.utf8.elementsEqual(source.utf8) }
                return saved.elementsEqual(source.utf8)
            }
            if matches(original) { return false }

            // The 0.73.1 catalog still included the checkout's conditional
            // import. Reconstruct that exact entry from trusted bytes only.
            let header = "#if canImport(SwiftUI)\n"
            guard example == .slalom, path == "Sources/Slalom/SlalomApp.swift",
                  folder?.summary?.dependencies.first?.matches(url: OrbitExample.shakerURL, exact: "0.73.1") == true,
                  original.utf8.starts(with: header.utf8) else { return true }
            let conditional = "#if !SWIFT_PACKAGE && canImport(SlalomGame)\nimport SlalomGame\n#endif\n"
            return !matches(header + conditional + original.dropFirst(header.count))
        }.sorted()
        guard !paths.isEmpty else { return nil }
        let target = folder?.summary?.targets[product]
        let canBuild = example == .slalom && target?.dependencies.isEmpty == true
            && target?.productsByPackage.isEmpty == true && target?.resources.isEmpty == true
        let upgrade = folder.flatMap { EarlierOrbit(in: $0, product: product) }
        return ExampleEdits(paths: paths, canBuild: canBuild, upgradeNotice: upgrade?.notice(liveGravity: liveGravity))
    }

    public enum Issue: Error, LocalizedError, Equatable {
        case unavailable, library, unsupportedDependency, multipleModules, resources, changed, tooLarge, missingSource
        public var errorDescription: String? {
            switch self {
            case .unavailable: "Choose an executable declared in Package.swift."
            case .library: "This product is a library. Run an executable that uses it."
            case .unsupportedDependency:
                "Shaker can use its bundled package only with the matching GitHub URL and version. Use SwiftPM to resolve other dependencies, or start from a new template."
            case .multipleModules:
                "This executable builds other local targets. Use SwiftPM to build the full dependency graph."
            case .resources: "This target uses package resources. Use SwiftPM to build the app with its resource bundle."
            case .changed: "The package or its source changed. Refresh the files and try again."
            case .tooLarge: "This product is too large to build in the editor. Use SwiftPM to run it."
            case .missingSource: "This product has no buildable Swift sources."
            }
        }
    }

    public let product: String
    public let sources: [String: Data]
    public let example: Example?
    private let folder: SwiftPackageFolder?
    private let file: ProjectFile?

    public static func example(in folder: SwiftPackageFolder?, product: String) -> Example? {
        guard let folder, let summary = folder.summary, !folder.hasDraft("Package.swift"),
              OrbitExample.usesBundledShaker(summary), summary.executableTargets[product] == product,
              let kind = Example(rawValue: product) else { return nil }
        let paths = Set(summary.sourcePaths(for: product, in: folder.paths))
        let required: [String]
        switch kind {
        case .orbit: required = ["Orbit/OrbitApp.swift", "Orbit/Abilities/Gravity.swift", "Orbit/SolarSystem.swift"]
        case .readingRoom: required = ["Sources/ReadingRoom/ReadingRoomApp.swift", "Sources/ReadingRoom/Scene.swift",
                                       "Sources/ReadingRoom/ReadingRoomView.swift"]
        case .slalom: required = ["Sources/Slalom/SlalomApp.swift", "Sources/Slalom/Course.swift",
                                  "Sources/Slalom/SlalomScene.swift"]
        }
        return required.allSatisfy { paths.contains($0) } ? kind : nil
    }

    public init(package: SwiftPackageFolder?, product: String, file: ProjectFile?) throws {
        self.product = product
        self.folder = package
        self.file = file
        if let package {
            guard package.unsavedCount == 0, let summary = package.summary,
                  let fresh = try SwiftPackageFolder(opening: package.directory),
                  fresh.manifestBytes == package.manifestBytes else { throw Issue.changed }
            guard let entry = summary.executableTargets[product], let target = summary.targets[entry] else {
                throw summary.libraries[product] != nil ? Issue.library : Issue.unavailable
            }
            guard summary.dependencies.isEmpty || OrbitExample.usesBundledShaker(summary) else {
                throw Issue.unsupportedDependency
            }
            let builtIn = Self.example(in: fresh, product: product)
            guard builtIn != nil || target.dependencies.isEmpty else { throw Issue.multipleModules }
            guard builtIn != nil || target.resources.isEmpty else { throw Issue.resources }
            let paths = summary.sourcePaths(for: product, in: fresh.paths)
            guard paths.elementsEqual(summary.sourcePaths(for: product, in: package.paths),
                                     by: { $0.utf8.elementsEqual($1.utf8) }) else { throw Issue.changed }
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
            example = builtIn
        } else {
            guard let file, file.isPlayerSource, !file.hasUnsavedChanges else { throw Issue.unavailable }
            guard file.original.count <= 4 * 1_024 * 1_024 else { throw Issue.tooLarge }
            sources = [file.file.lastPathComponent: try ProjectExport.saved(file)]
            example = nil
        }
    }

    public func validate() throws {
        let current = try Self(package: folder, product: product, file: file)
        guard current.sources == sources, current.example == example else { throw Issue.changed }
    }
}
