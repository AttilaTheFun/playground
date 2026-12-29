#if os(macOS) || os(Linux) || os(Windows)
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum ProjectMigration {
    private struct Index: Decodable {
        struct Project: Decodable { let id: String; let name: String }
        let projects: [Project]
    }

    /// Stage the entire old library beside the new one. Only the final
    /// rename makes an index visible. Retrying ignores abandoned staging
    /// directories and never merges over a user's edits.
    static func copyIfNeeded(in support: URL, manager fm: FileManager = .default) throws {
        let old = support.appendingPathComponent("playground", isDirectory: true)
        let target = support.appendingPathComponent("shaker", isDirectory: true)
        guard fm.fileExists(atPath: old.path) else { return }
        if fm.fileExists(atPath: target.path), try !fm.contentsOfDirectory(atPath: target.path).isEmpty { return }
        guard try old.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // A folder left by first launch can contain settings but no
        // library. Listing it distinguishes absence from a read error.
        guard try fm.contentsOfDirectory(atPath: old.path).contains("projects.json") else { return }
        let stage = support.appendingPathComponent(".shaker-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        try fm.copyItem(at: old, to: stage)
        guard let files = fm.enumerator(at: stage, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
            throw CocoaError(.fileReadUnknown)
        }
        for case let file as URL in files {
            guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let data = try Data(contentsOf: stage.appendingPathComponent("projects.json"))
        let index = try JSONDecoder().decode(Index.self, from: data)
        // Preserve indexed projects without App.swift, including their chats.
        for project in index.projects {
            guard !project.id.isEmpty, !project.id.contains("/"), !project.id.contains("\\"),
                project.id != ".", project.id != ".." else { throw CocoaError(.fileReadCorruptFile) }
        }
        #if canImport(Darwin) || canImport(Glibc)
        // rename refuses to replace a directory that gained any entries
        // while the copy was in progress. Never recursively remove target.
        guard rename(stage.path, target.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        #else
        try fm.moveItem(at: stage, to: target)
        #endif
    }
}
#endif
