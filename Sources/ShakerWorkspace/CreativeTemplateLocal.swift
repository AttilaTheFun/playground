import Foundation

/// For callers working with a local framework checkout. The default project
/// templates use a released dependency and need no local directory grant.
extension CreativeTemplate {
    public enum Issue: LocalizedError, Equatable {
        case package, location, spelling, ambiguousManifest
        public var errorDescription: String? {
            switch self {
            case .package:
                "Choose a Shaker package with ShakerEditor, ShakerEditorDescription and ShakerMedia library products."
            case .location:
                "Save the new project beside the selected Shaker folder or in a separate folder under a common parent."
            case .spelling:
                "Use letters A–Z, digits, hyphens and underscores for the Shaker folder. Move it closer to the project to avoid spaces or hidden folders in the relative path."
            case .ambiguousManifest:
                "Choose a package with one Package.swift and no alternate Swift version manifests."
            }
        }
    }

    /// Preview the exact local dependency. No manifest is executed. Both
    /// locations must be distinct and the new project must not exist.
    public static func dependencyPath(for destination: URL, shaker: PackageDirectory) throws -> String {
        let (_, target) = try ProjectBundle.destination(destination)
        try shaker.check()
        let start = target.pathComponents, end = shaker.url.pathComponents
        let shared = zip(start, end).prefix { $0.utf8.elementsEqual($1.utf8) }.count
        guard shared > 1, shared < start.count, shared < end.count,
              start.count - shared <= 64, end.count - shared <= 64,
              start[shared].lowercased() != end[shared].lowercased() else { throw Issue.location }
        let suffix = end.dropFirst(shared)
        func valid(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95
        }
        guard shaker.url.lastPathComponent.utf8.allSatisfy(valid),
              suffix.allSatisfy({ part in
                  !part.isEmpty && !part.hasPrefix(".") && !part.hasPrefix("bazel-")
                      && !["build", "DerivedData", "node_modules", "Pods", "Carthage"].contains(part)
                      && part.utf8.allSatisfy { valid($0) || $0 == 46 }
              }) else { throw Issue.spelling }
        let relative = String(repeating: "../", count: start.count - shared) + suffix.joined(separator: "/")
        guard relative.utf8.count <= 4096 else { throw Issue.location }
        try checkManifest(in: shaker)
        return relative
    }

    // SwiftPM can prefer a version-specific manifest to Package.swift.
    // Check only the selected directory's immediate names before reading it.
    private static func checkManifest(in shaker: PackageDirectory) throws {
        var failure: (any Error)?
        guard let entries = FileManager.default.enumerator(
            at: shaker.url, includingPropertiesForKeys: [], options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, error in failure = error; return false }
        ) else { throw Issue.package }
        var found = false
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            guard index < 10_000, let child = entry as? URL else { throw Issue.package }
            let name = child.lastPathComponent.lowercased()
            if name == "package.swift" {
                guard !found, child.lastPathComponent == "Package.swift" else { throw Issue.ambiguousManifest }
                found = true
            } else if name.hasPrefix("package@swift-") && name.hasSuffix(".swift") {
                throw Issue.ambiguousManifest
            }
        }
        if let failure { throw failure }
        guard found else { throw Issue.package }
        let data = try ProjectExport.read("Package.swift", in: shaker, limit: 65_536)
        guard let summary = PackageSummary(source: data),
              ["ShakerEditor", "ShakerMedia", "ShakerEditorDescription"].allSatisfy({
                  summary.libraries[$0] == [$0] && summary.targets[$0]?.kind == .regular
              }) else { throw Issue.package }
        try shaker.check()
    }

    /// Pass the package folder chosen for this template. The host remains
    /// responsible for any subsequent package review and build permissions.
    public func create(at destination: URL, shaker: PackageDirectory) throws -> URL {
        let relative = try Self.dependencyPath(for: destination, shaker: shaker)
        let name = destination.pathExtension.lowercased() == "shaker"
            ? destination.deletingPathExtension().lastPathComponent : destination.lastPathComponent
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 180,
              !name.hasPrefix("."), !name.contains("\""), name.rangeOfCharacter(from: .newlines) == nil,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw StarterApp.Failure.invalidName }
        let files = try files(named: name, package: shaker.url.lastPathComponent, path: relative)
        try shaker.check()
        return try ProjectBundle.create(at: destination, files: files)
    }
}
