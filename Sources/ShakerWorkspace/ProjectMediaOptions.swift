import Foundation
import ShakerEditorDescription
import ShakerMedia

/// Shared checks over an already granted package inventory. The host owns
/// persistence, permission checks, publication and revision tracking.
public enum ProjectMediaOptions {
    public struct Location: Hashable, Sendable {
        public let target: String
        public let directory: String
        public let resources: [String]
        fileprivate let project: String

        fileprivate func path(_ leaf: String) -> String {
            directory == "." ? leaf : directory + "/" + leaf
        }
    }

    public enum Source: Hashable, Sendable {
        case gradient, tone, deck, document, spreadsheet, resource(String)
    }

    public enum Issue: LocalizedError, Equatable {
        case name, duplicate, target, editor, resource, stale

        public var errorDescription: String? {
            switch self {
            case .name: "Enter a document name using letters, numbers, spaces, hyphens or underscores."
            case .duplicate: "That filename already exists in the target. Choose a different name."
            case .target: "Choose a source folder in a target that declares ShakerEditor and ShakerMedia."
            case .editor: "Enable the corresponding editor in Editor.swift and save your changes."
            case .resource: "Choose a BMP or WAV packaged by the selected target."
            case .stale: "The project changed. Refresh its files before creating a document."
            }
        }
    }

    public static func locations(in manifest: PackageSummary, project: String,
                                 directories available: Set<String>, resources files: Set<String>) -> [Location] {
        var result = [Location]()
        for (name, target) in manifest.targets.sorted(by: { $0.key < $1.key }) {
            guard target.kind == .regular || target.kind == .executable else { continue }
            let local = target.dependencies.filter { manifest.targets[$0]?.kind == .regular }
            let imports = Set(target.productsByPackage.values.joined()).union(local)
            guard imports.contains("ShakerEditor"), imports.contains("ShakerMedia") else { continue }
            func fullPath(_ entry: String) -> String {
                if entry == "." { return target.path }
                return target.path == "." ? entry : target.path + "/" + entry
            }
            let directories = Set((target.sources ?? ["."]).map(fullPath))
            let declared = target.resources.map(fullPath)
            let excluded = target.exclude.map(fullPath)
            let resources = files.filter { path in
                func matches(_ root: String) -> Bool { path == root || path.hasPrefix(root + "/") }
                guard declared.contains(where: matches), !excluded.contains(where: matches) else { return false }
                if path.lowercased().hasSuffix(".bmp") {
                    return (try? ImageInput.resource(path).validateReference([])) != nil
                }
                if path.lowercased().hasSuffix(".wav") {
                    return (try? AudioInput.resource(path).validateReference([])) != nil
                }
                return false
            }.sorted()
            for directory in directories.sorted() where directory == "." || available.contains(directory) {
                let choice = Location(target: name, directory: directory, resources: resources,
                                      project: project)
                if manifest.sourceTarget(containing: choice.path("NewMedia.swift")) == name {
                    result.append(choice)
                }
            }
        }
        return result
    }

    public static func sources(at location: Location, configuration: EditorConfiguration) -> [Source] {
        var choices = [Source]()
        if configuration.editors.contains(.image) { choices.append(.gradient) }
        if configuration.editors.contains(.audio) { choices.append(.tone) }
        if configuration.editors.contains(.deck) { choices.append(.deck) }
        if configuration.editors.contains(.document) { choices.append(.document) }
        if configuration.editors.contains(.spreadsheet) { choices.append(.spreadsheet) }
        for path in location.resources {
            let isImage = path.lowercased().hasSuffix(".bmp")
            if configuration.editors.contains(isImage ? .image : .audio) { choices.append(.resource(path)) }
        }
        return choices
    }

    public static func path(named name: String, at location: Location, in manifest: PackageSummary,
                            project: String, paths: [String], directories: Set<String>) throws -> String {
        var stem = name.trimmingCharacters(in: .whitespaces)
        if stem.lowercased().hasSuffix(".swift") { stem.removeLast(6) }
        guard stem.utf8.count <= 180, stem.last != " ",
              !["main", "package", "editor", "resource_bundle_accessor"].contains(stem.lowercased()),
              stem.contains(where: { $0.isLetter || $0.isNumber }),
              stem.allSatisfy({ $0.isLetter || $0.isNumber || " _-".contains($0) }) else { throw Issue.name }
        let leaf = stem + ".swift"
        let path = location.path(leaf)
        guard project == location.project, let target = manifest.targets[location.target],
              manifest.sourceTarget(containing: path) == location.target,
              (try? ProjectExport.components(path)) != nil else { throw Issue.target }
        guard !paths.contains(where: {
            target.contains($0) && $0.split(separator: "/").last?.lowercased() == leaf.lowercased()
        }), !directories.contains(path)
        else { throw Issue.duplicate }
        return path
    }

    public static func recipe(_ source: Source) -> MediaDocument {
        switch source {
        case .gradient: .image(ImageRecipe())
        case .tone: .audio(AudioRecipe())
        case .deck: .deck(.starter)
        case .document: .document(.starter)
        case .spreadsheet: .spreadsheet(.starter)
        case .resource(let file):
            file.lowercased().hasSuffix(".bmp")
                ? .image(ImageRecipe(source: .resource(file)))
                : .audio(AudioRecipe(source: .resource(file)))
        }
    }
}
