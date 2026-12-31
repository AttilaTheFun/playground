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

    public static func entry(package: SwiftPackageFolder?, project: ProjectFile?, product: String,
                             hasUnsavedChanges: Bool) -> String? {
        guard let package else { return project?.isPlayerSource == true ? project?.file.lastPathComponent : nil }
        guard let summary = package.summary, !package.hasDraft("Package.swift") else { return nil }
        if project?.file == package.root.appendingPathComponent("Package.swift"), hasUnsavedChanges { return nil }
        let selected = product.isEmpty && summary.executables.count == 1 ? summary.executables[0] : product
        guard let executable = summary.executableTargets[selected] else { return nil }
        // The Swift index omits resources, including entire resource-only
        // targets. A single-file build cannot create their bundles.
        var pending = [executable]
        var visited = Set<String>()
        while let name = pending.popLast() {
            guard visited.insert(name).inserted else { continue }
            guard let target = summary.targets[name], target.resources.isEmpty else { return nil }
            pending += target.dependencies
        }
        let paths = summary.sourcePaths(for: selected, in: package.paths)
        guard paths.count == 1, let path = paths.first else { return nil }
        let leaf = (path as NSString).lastPathComponent.lowercased()
        guard leaf != "package.swift", !leaf.hasPrefix("package@swift-") else { return nil }
        return path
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
        guard let fresh = try SwiftPackageFolder(opening: package.directory), fresh.summary == package.summary,
              entry(package: fresh, project: nil, product: product, hasUnsavedChanges: false) == path else {
            throw ProjectExportError.changed
        }
        return try ProjectExport.read(path, in: package.directory, limit: 64 * 1_024 * 1_024)
    }

    /// Keep previews in editable Xcode projects. Remove the plain Isomer
    /// import that portable templates also carry in their header.
    public var appleSource: String {
        text.replacingOccurrences(of: #"(?m)^[ \t]*import[ \t]+Isomer[ \t]*\r?$"#, with: "", options: .regularExpression)
    }

    /// A direct app export always builds the authored entry point, even
    /// when the editor is currently displaying a different preview.
    public func appleApplication() throws -> String {
        try ProjectPreview.application(appleSource)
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
        let unsupported = [
            #"\bmacro\b|\bimport\b(?![ \t]+(?:SwiftUI|Swift|Foundation|Observation|Combine|CoreGraphics|Darwin)[ \t]*(?://[^\r\n]*)?(?:\r?\n|$))"#,
            #"#\s*(?!(?:if|elseif|else|endif|available|unavailable|selector)\b)"#,
            #"@\s*(?!(?:main|MainActor|State|StateObject|Environment|EnvironmentObject|ObservedObject|Binding|AppStorage|SceneStorage|Published|ViewBuilder|FocusState|GestureState|Namespace|ScaledMetric|AccessibilityFocusState|escaping|Sendable|available|preconcurrency)\b)"#,
        ]
        guard source.utf8.count <= 1_048_576, source.contains("@main"), source.contains("import SwiftUI"),
              !unsupported.contains(where: { source.range(of: $0, options: .regularExpression) != nil }) else {
            throw ProjectExportError.unsupportedApp
        }
        try ProjectExport.checkForPrivateMaterial(Data(source.utf8), name: "App.swift")
    }
}
