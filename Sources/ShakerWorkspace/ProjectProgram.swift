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
            let members = summary.sourcePaths(for: product, in: paths)
            if product == "Orbit", members.contains("Orbit/Abilities/Gravity.swift") {
                return "Orbit/Abilities/Gravity.swift"
            }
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
                  fresh.summary == summary else { throw Issue.changed }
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
            guard paths == summary.sourcePaths(for: product, in: package.paths) else { throw Issue.changed }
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
