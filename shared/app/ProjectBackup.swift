#if os(macOS) || os(Linux)
import Foundation

/// Snapshot the libraries before the package sidebar first opens. The
/// editor only registers directories outside Application Support, so
/// there is no need to make a second copy of external checkouts.
enum ProjectBackup {
    private static let receipt = "Shaker 0.73\n"

    @discardableResult
    static func prepare(in support: URL, manager fm: FileManager = .default) throws -> URL? {
        let parent = support.appendingPathComponent("Shaker Backups", isDirectory: true)
        let final = parent.appendingPathComponent("Before 0.73.0", isDirectory: true)
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        func exists(_ directory: URL) throws -> Bool {
            do {
                let info = try fm.attributesOfItem(atPath: directory.path)
                guard info[.type] as? FileAttributeType == .typeDirectory else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return true
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return false
            }
        }
        func verified() throws -> URL? {
            let file = final.appendingPathComponent(".complete")
            guard try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular,
                  try Data(contentsOf: file) == Data(receipt.utf8) else { throw CocoaError(.fileReadCorruptFile) }
            return try fm.contentsOfDirectory(atPath: final.path).contains(where: { $0 != ".complete" }) ? final : nil
        }
        if try !exists(parent) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: attributes)
        }
        if try exists(final) { return try verified() }
        let stage = parent.appendingPathComponent(".prepare-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: attributes)
        defer { try? fm.removeItem(at: stage) }
        var hasShaker = false
        for name in ["shaker", "Shaker Studio", "playground"] {
            if name == "playground" && hasShaker { continue }
            let folder = support.appendingPathComponent(name, isDirectory: true)
            guard try exists(folder) else { continue }
            let contents = try fm.contentsOfDirectory(atPath: folder.path)
            if name == "shaker" { hasShaker = !contents.isEmpty }
            let destination = stage.appendingPathComponent(name, isDirectory: true)
            for item in contents where name != "shaker" || item != "runs" {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: attributes)
                try fm.copyItem(at: folder.appendingPathComponent(item), to: destination.appendingPathComponent(item))
            }
        }
        try Data(receipt.utf8).write(to: stage.appendingPathComponent(".complete"), options: .atomic)
        do {
            try fm.moveItem(at: stage, to: final)
        } catch {
            // Another window may have completed the same upgrade first.
            guard try exists(final) else { throw error }
        }
        return try verified()
    }
}
#endif
