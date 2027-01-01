import Foundation

/// Immutable input for a single-file app build. A selected product may be
/// compiled while a different file is open in the editor. In that case use
/// only the product's saved entry, never the current editor text.
public struct ProjectExportInput: Sendable {
    public let text: String
    private let package: SwiftPackageFolder?
    private let standalone: ProjectFile?
    private let product: String
    private let path: String
    private let original: Data

    private static func selection(_ summary: PackageSummary, _ product: String) -> (String, PackageSummary.Target)? {
        let selected = product.isEmpty && summary.executables.count == 1 ? summary.executables[0] : product
        guard let executable = summary.executableTargets[selected], let target = summary.targets[executable] else { return nil }
        return (selected, target)
    }

    /// Index only. A package may also contain built-in products, but export
    /// never substitutes one for a build or supplies its dependency graph.
    public static func appFiles(package: SwiftPackageFolder?, project: ProjectFile?, product: String,
                                hasUnsavedChanges: Bool) -> [String] {
        guard let package else {
            guard let project, project.isPlayerSource else { return [] }
            return [project.file.lastPathComponent]
        }
        guard let summary = package.summary, !package.hasDraft("Package.swift") else { return [] }
        if project?.file == package.root.appendingPathComponent("Package.swift"), hasUnsavedChanges { return [] }
        guard let (selected, target) = selection(summary, product),
              target.kind == .executable, target.resources.isEmpty, target.dependencies.isEmpty else { return [] }
        // New Project declares ShakerScene even for a plain SwiftUI app.
        // Validate that the saved build does not use it before compiling.
        let bundled = BundledShaker.usesBundledShaker(summary)
        guard target.productsByPackage.isEmpty ||
                (bundled && target.productsByPackage == ["shaker": ["ShakerScene"]]) else { return [] }
        let paths = summary.sourcePaths(for: selected, in: package.paths)
        guard paths.count <= 1 || summary.dependencies.isEmpty || bundled else { return [] }
        guard paths.count <= 256, paths.allSatisfy({ path in
            let leaf = (path as NSString).lastPathComponent.lowercased()
            return leaf != "package.swift" && !leaf.hasPrefix("package@swift-")
        }) else { return [] }
        return paths
    }

    private static func checkDependency(_ text: String, target: PackageSummary.Target) throws {
        guard !target.productsByPackage.isEmpty else { return }
        if try ProjectPreview.usesIdentifier("ShakerScene", in: text) {
            throw ProjectExportError.requiresShakerScene
        }
    }

    private static func checkSource(_ bytes: Data, path: String) throws {
        do {
            try ProjectExport.checkForPrivateMaterial(bytes, name: path)
        } catch ProjectExportError.privateMaterial {
            // Show enough of the package path to distinguish duplicate names.
            // Never include a machine path or the matching content.
            _ = try ProjectExport.components(path)
            throw ProjectExportError.privateMaterial(path)
        }
    }

    public static func entry(package: SwiftPackageFolder?, project: ProjectFile?, product: String,
                             hasUnsavedChanges: Bool) -> String? {
        let paths = appFiles(package: package, project: project, product: product, hasUnsavedChanges: hasUnsavedChanges)
        return paths.count == 1 ? paths.first : nil
    }

    /// Multi-file builds always use a saved product. Keep the individual
    /// files so Swift's file-scoped names, imports and access control survive.
    public static func savedProduct(package: SwiftPackageFolder, project: ProjectFile?, product: String,
                                    hasUnsavedChanges: Bool, source: String) throws -> ProjectProgram {
        let paths = appFiles(package: package, project: project, product: product, hasUnsavedChanges: hasUnsavedChanges)
        guard paths.count > 1, !hasUnsavedChanges, project?.hasUnsavedChanges != true,
              let summary = package.summary, let (selected, target) = selection(summary, product)
        else { throw ProjectExportError.changed }
        let program = try ProjectProgram(package: package, product: selected, file: project)
        for path in paths {
            guard let bytes = program.sources[path] else { throw ProjectExportError.changed }
            if project?.file == package.root.appendingPathComponent(path), !source.utf8.elementsEqual(bytes) {
                throw ProjectExportError.changed
            }
            try checkSource(bytes, path: path)
            try checkDependency(String(decoding: bytes, as: UTF8.self), target: target)
        }
        return program
    }

    public init(package: SwiftPackageFolder?, project: ProjectFile?, product: String,
                hasUnsavedChanges: Bool, source: String) throws {
        guard let path = Self.entry(package: package, project: project, product: product,
                                    hasUnsavedChanges: hasUnsavedChanges) else { throw ProjectExportError.changed }
        self.path = path
        self.package = package
        self.product = product
        standalone = package == nil ? project : nil
        if let package {
            original = try Self.member(path, of: product, in: package)
            if let project, project.file == package.root.appendingPathComponent(path) {
                guard project.original == original else { throw ProjectExportError.changed }
                text = source
            } else {
                guard !package.hasDraft(path) else { throw ProjectExportError.changed }
                guard let saved = String(data: original, encoding: .utf8) else { throw ProjectError.invalidText }
                text = saved
            }
            if let summary = package.summary, let (_, target) = Self.selection(summary, product) {
                try Self.checkDependency(text, target: target)
            }
        } else {
            guard let project, project.isPlayerSource else { throw ProjectExportError.unsafePath }
            original = try ProjectExport.saved(project)
            text = source
        }
        guard hasUnsavedChanges || text.utf8.elementsEqual(original) else { throw ProjectExportError.changed }
        try ProjectExport.checkForPrivateMaterial(Data(text.utf8), name: "App.swift")
    }

    /// Recheck after waiting for the shared compiler and before handing the
    /// product to the save panel. Only literal target declarations are read.
    public func validate() throws {
        if let package {
            guard try Self.member(path, of: product, in: package) == original else { throw ProjectExportError.changed }
        } else if let standalone {
            _ = try ProjectExport.saved(standalone)
        } else { throw ProjectExportError.changed }
    }

    private static func member(_ path: String, of product: String, in package: SwiftPackageFolder) throws -> Data {
        guard let fresh = try SwiftPackageFolder(opening: package.directory), fresh.manifestBytes == package.manifestBytes,
              entry(package: fresh, project: nil, product: product, hasUnsavedChanges: false) == path else {
            throw ProjectExportError.changed
        }
        return try ProjectExport.read(path, in: package.directory, limit: 64 * 1_024 * 1_024)
    }

    /// Keep previews in editable Xcode projects. Remove the plain Isomer
    /// import that portable templates also carry in their header.
    public var appleSource: String {
        Self.appleSource(text)
    }

    private static func appleSource(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?m)^[ \t]*import[ \t]+Isomer[ \t]*\r?$"#, with: "", options: .regularExpression)
    }

    /// A direct app export always builds the authored entry point, even
    /// when the editor is currently displaying a different preview.
    public func appleApplication() throws -> String {
        try ProjectPreview.application(appleSource)
    }

    public static func appleApplications(_ program: ProjectProgram) throws -> [String] {
        try appleInputs(program).map { $0.source }
    }

    public static func appleInputs(_ program: ProjectProgram) throws -> [(path: String, source: String)] {
        try program.sources.sorted { $0.key < $1.key }.map { path, source in
            (path, try ProjectPreview.application(appleSource(String(decoding: source, as: UTF8.self))))
        }
    }

    /// Replace only a diagnostic's location. A real file can itself be
    /// called ShakerInput1.swift, and a message can quote a staged name.
    public static func diagnostics(_ text: String, paths: [String: String]) -> String {
        text.components(separatedBy: "\n").map { line in
            guard let colon = line.firstIndex(of: ":"),
                  let path = paths[String(line[..<colon])] else { return line }
            return path + String(line[colon...])
        }.joined(separator: "\n")
    }

    /// The bundled compiler supports its own SwiftUI and Observation
    /// macros. Reject explicit macro implementations and file directives.
    public func webSource() throws -> String {
        let application = try ProjectPreview.application(text)
        try Self.validateWasmSource(application)
        return application
    }

    /// Used by the editor's app and preview builds and by website export.
    public static func validateWasmSource(_ application: String) throws {
        guard application.range(of: #"#\s*(?:externalMacro|embed|sourceLocation|filePath)\b|\bmacro\s+\w+"#,
                                options: .regularExpression) == nil else { throw ProjectExportError.unsupportedWebSource }
    }

    // Deliberately conservative, including comments and inactive blocks.
    // Export an Xcode project for custom imports, macros or wrappers.
    public static func validateDirectBuild(_ source: String) throws {
        try validateDirectBuild([source])
    }

    public static func validateDirectBuild(_ sources: [String]) throws {
        try validateDirectBuild(inputs: sources.map { ("App.swift", $0) })
    }

    public static func validateDirectBuild(inputs: [(path: String, source: String)]) throws {
        let unsupported = [
            #"\bmacro\b|\bimport\b(?![ \t]+(?:SwiftUI|Swift|Foundation|Observation|Combine|CoreGraphics|Darwin)[ \t]*(?://[^\r\n]*)?(?:\r?\n|$))"#,
            #"#\s*(?!(?:if|elseif|else|endif|available|unavailable|selector)\b)"#,
            #"@\s*(?!(?:main|MainActor|State|StateObject|Environment|EnvironmentObject|ObservedObject|Binding|AppStorage|SceneStorage|Published|ViewBuilder|FocusState|GestureState|Namespace|ScaledMetric|AccessibilityFocusState|escaping|Sendable|available|preconcurrency)\b)"#,
        ]
        guard inputs.count <= 256,
              inputs.contains(where: { $0.source.contains("@main") && $0.source.contains("import SwiftUI") }) else {
            throw ProjectExportError.unsupportedApp
        }
        var remaining = 1_048_576
        for (path, source) in inputs {
            guard source.utf8.count <= remaining,
                  !unsupported.contains(where: { source.range(of: $0, options: .regularExpression) != nil }) else {
                throw ProjectExportError.unsupportedApp
            }
            remaining -= source.utf8.count
            try checkSource(Data(source.utf8), path: path)
        }
    }
}
