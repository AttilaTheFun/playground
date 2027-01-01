#if (os(Linux) || os(Windows)) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace

/// Packages created by the desktop app live beside Examples. The legacy
/// single-file index never owns these directories or their contents.
struct LocalPackages {
    let root: URL
    private(set) var projects: [URL] = []
    var problem: String?

    private func container() throws -> PackageDirectory {
        let url = root.resolvingSymlinksInPath().appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard let directory = try PackageDirectory(opening: url, matching: url.path) else {
            throw ProjectError.unsafeFile
        }
        return directory
    }

    mutating func refresh() {
        do {
            let directory = try container()
            let children = try FileManager.default.contentsOfDirectory(at: directory.url,
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            let files = children.filter { child in
                guard child.pathExtension == "shaker",
                      let folder = try? PackageDirectory(opening: child, matching: child.path),
                      (try? folder.manifest()) != nil else { return false }
                return true
            }
            try directory.check()
            projects = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    mutating func create(named name: String, from template: ProjectTemplate) throws -> URL {
        let title = name.hasSuffix(".shaker") ? String(name.dropLast(7)) : name
        // Validate the user's entire name before using it as a path component.
        let files = try template.files(named: title)
        let parent = try container()
        let target = parent.url.appendingPathComponent(title + ".shaker", isDirectory: true)
        try parent.check()
        let package = try ProjectBundle.create(at: target, files: files)
        refresh()
        return package
    }
}
#endif
