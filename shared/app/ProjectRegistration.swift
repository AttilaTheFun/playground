#if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
import Foundation
import ShakerProjectLibrary

/// The bundled ZIP is initial content, never a separate kind of project.
/// The catalog receipt is independent of installation, so forgetting the
/// folder in the sidebar doesn't delete the user's files or re-add them.
@MainActor enum ProjectRegistration {
    static func registerOnce(_ examples: URL?, in library: ProjectLibrary) throws {
        let marker = ShakerFiles.url(".catalogued-examples")
        guard let folder = examples, !FileManager.default.fileExists(atPath: marker.path) else { return }
        let bookmark = try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                               relativeTo: nil)
        try library.open(folder, bookmark: bookmark, select: false)
        try Data().write(to: marker, options: .withoutOverwriting)
    }

    static func title(_ folder: URL) -> String {
        if folder.pathExtension.lowercased() == "shaker" { return folder.deletingPathExtension().lastPathComponent }
        return folder.lastPathComponent
    }
}
#endif
