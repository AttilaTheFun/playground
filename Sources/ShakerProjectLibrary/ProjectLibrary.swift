import Foundation
import SwiftSQL
import ShakerWorkspace
#if os(Linux)
import CShakerDirectoryIdentity
#endif

/// Durable references to package directories. Taking a snapshot never needs
/// access to the filesystem or to a project's security-scoped bookmark.
public final class ProjectLibrary: Sendable {
    public struct Project: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let path: String
        /// Preserved if this catalog previously held non-native references.
        public let isVirtual: Bool
        /// Old rows and filesystems without persistent identity require a fresh grant.
        public let directoryIdentity: String?
        public let bookmark: Data?
        public let executable: String?
        public let product: String?
        /// A package-relative hint. The caller resolves it through the current file index.
        public let source: String?
        public let revision: Int

        public var directory: URL? {
            isVirtual ? nil : URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    public struct Snapshot: Equatable, Sendable {
        public let projects: [Project]
        public let selection: String?
        public var selected: Project? { projects.first { $0.id == selection } }

        public init(projects: [Project] = [], selection: String? = nil) {
            self.projects = projects
            self.selection = selection
        }
    }

    public enum Failure: LocalizedError, Equatable, CustomStringConvertible {
        case incompatibleDatabase, corrupt, invalidPath, notPackage, missing, conflict, duplicate, changedFolder
        public var errorDescription: String? { description }

        public var description: String {
            switch self {
            case .incompatibleDatabase: "Open a Shaker project library created by a compatible version."
            case .corrupt: "The project library is damaged. The original file has been left in place."
            case .invalidPath: "Choose a valid project folder and package-relative file."
            case .notPackage: "Choose a folder containing a regular Package.swift file."
            case .missing: "This project is no longer in the library."
            case .conflict: "This project changed in another window. Refresh the library and try again."
            case .duplicate: "That folder already belongs to another project."
            case .changedFolder: "The saved folder has changed. Choose the project folder again to relink it."
            }
        }
    }

    private let db: Database

    /// Supply a dedicated file in application support, outside the package.
    /// The host owns all security-scoped access to opened directories.
    public init(path: String = ":memory:") throws {
        guard !path.isEmpty, !path.utf8.contains(0) else { throw Failure.invalidPath }
        if path != ":memory:" {
            guard path.hasPrefix("/") else { throw Failure.invalidPath }
            let files = FileManager.default
            if let type = try? files.attributesOfItem(atPath: path)[.type] as? FileAttributeType,
               type != .typeRegular { throw Failure.invalidPath }
        }
        db = try Database(path: path, busyTimeout: .milliseconds(250))
        try Self.prepare(db)
    }

    public func snapshot() throws -> Snapshot {
        try db.transaction { try Self.read($0) }
    }

    /// Take a consistent snapshot before a host can rewrite build 6 identifiers.
    /// The host supplies a private backup folder outside every editable project.
    /// A later launch with some other old rows must keep the first snapshot.
    @discardableResult
    public func backUpLegacyCatalog(in folder: URL) throws -> URL? {
        let original = try snapshot()
        guard original.projects.contains(where: { project in
            guard let id = project.directoryIdentity else { return false }
            let parts = id.split(separator: ":", omittingEmptySubsequences: false)
            return parts.count == 4 && (Int32(parts[0]) != nil || UInt64(parts[0]) != nil)
        }) else { return nil }
        let files = FileManager.default
        guard folder.isFileURL, try files.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw Failure.invalidPath }
        let destination = folder.appendingPathComponent("Before folder ID update.sqlite")
        func verified(_ url: URL) throws -> Snapshot {
            guard try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
            else { throw Failure.invalidPath }
            let copy = try Database(path: url.path, options: .readOnly)
            try copy.execute("PRAGMA trusted_schema = OFF")
            return try copy.transaction { tx in
                guard try tx.query("PRAGMA application_id", row: { $0.int(0) }) == [0x53484B52],
                      try tx.query("PRAGMA quick_check(1)", row: { $0.text(0) }) == ["ok"]
                else { throw Failure.corrupt }
                return try Self.read(tx)
            }
        }
        if files.fileExists(atPath: destination.path) {
            _ = try verified(destination)
        } else {
            // Copy through SQLite, including committed pages from a write-ahead log.
            let file = folder.appendingPathComponent(".catalog-" + UUID().uuidString)
            defer { try? files.removeItem(at: file) }
            try db.run("VACUUM INTO ?", file.path)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            guard try verified(file) == original else { throw Failure.conflict }
            do { try files.moveItem(at: file, to: destination) }
            catch {
                guard files.fileExists(atPath: destination.path) else { throw error }
                _ = try verified(destination)
            }
        }
        return destination
    }

    /// Opening an existing directory focuses its row and retains its last
    /// editor selection. A fresh bookmark replaces an earlier grant.
    @discardableResult
    public func open(_ folder: URL, name: String? = nil, bookmark: Data? = nil, select: Bool = true) throws -> Project {
        let directory = try Self.package(folder)
        let path = directory.url.path
        let identity = directory.identity
        let title = name ?? directory.url.lastPathComponent
        guard Self.label(title) else { throw Failure.invalidPath }
        return try db.transaction(.immediate) { tx in
            let project: Project
            let existing = try Self.locate(path, in: tx)
            try Self.checkOwner(identity, allowing: existing?.id, in: tx)
            if let old = existing {
                let unchanged = Self.matches(old.directoryIdentity, identity)
                guard old.directoryIdentity == nil || unchanged else { throw Failure.changedFolder }
                let grant = bookmark ?? (unchanged ? old.bookmark : nil)
                project = try Self.update(old, path: path, identity: identity, name: name ?? old.name, bookmark: grant, in: tx)
            } else {
                let id = UUID().uuidString
                guard try tx.run("""
                    INSERT INTO projects(id, name, path, virtual, bookmark, directory_id) VALUES (?, ?, ?, 0, ?, ?)
                    """, id, title, path, bookmark.map { Array($0) }, identity) == 1 else { throw Failure.corrupt }
                project = try Self.find(id, in: tx)
            }
            if select { try Self.focus(project.id, in: tx) }
            return project
        }
    }

    /// Pass the URL granted by the resolved bookmark after starting access.
    /// Use the stored directory only if the host already has direct access.
    /// Moving or replacing the directory requires an explicit relink.
    public static func checkedFolder(for project: Project, granted: URL? = nil) throws -> URL {
        guard !project.isVirtual, let directory = granted ?? project.directory else { throw Failure.invalidPath }
        return try package(directory, matching: project).url
    }

    /// Index a previously granted package off the main actor. The host keeps
    /// its security scope active for the editor's lifetime. No database lock
    /// is held while reading the checkout, and a forgotten or renewed grant
    /// invalidates the result without moving the user's selection.
    /// The optional resource inventory stays in memory for this checkout.
    public func reopen(_ project: Project, granted url: URL, includingResources: Bool = false) throws -> SwiftPackageFolder {
        guard !project.isVirtual else { throw Failure.invalidPath }
        try Task.checkCancellation()
        let before = try db.transaction { try Self.current(project, in: $0) }
        let (directory, identity) = try Self.reference(url, matching: before)
        guard let folder = try SwiftPackageFolder(opening: directory, includingResources: includingResources)
        else { throw Failure.notPackage }
        try Task.checkCancellation()
        try directory.check()
        try db.transaction(before.directoryIdentity == identity ? .deferred : .immediate) { tx in
            try Task.checkCancellation()
            let row = try Self.current(before, in: tx)
            guard row.directoryIdentity != identity else { return }
            guard Self.matches(row.directoryIdentity, identity) else { throw Failure.conflict }
            try Self.checkOwner(identity, allowing: row.id, in: tx)
            _ = try Self.update(row, path: row.path, identity: identity, name: row.name, bookmark: row.bookmark, in: tx)
        }
        try directory.check()
        return folder
    }

    public func select(_ id: String?) throws {
        try db.transaction(.immediate) { tx in
            if let id { _ = try Self.find(id, in: tx) }
            try Self.focus(id, in: tx)
        }
    }

    /// The executable can stay selected while a library's source is visible.
    /// Retain the returned value for further edits to this row.
    @discardableResult
    public func remember(_ project: Project, executable: String?, product: String?, source: String?) throws -> Project {
        let executable = executable == "" ? nil : executable
        let product = product == "" ? nil : product
        let source = source == "" ? nil : source
        guard Self.validCursor(executable, product, source) else { throw Failure.invalidPath }
        return try db.transaction(.immediate) { tx in
            let current = try Self.current(project, in: tx)
            if Self.same(current.executable, executable), Self.same(current.product, product),
               Self.same(current.source, source) { return current }
            guard try tx.run("""
                UPDATE projects SET executable = ?, product = ?, source = ?, revision = revision + 1 WHERE id = ?
                """, executable, product, source, project.id) == 1 else { throw Failure.corrupt }
            return try Self.find(project.id, in: tx)
        }
    }

    /// A relink keeps the ID, order and editor selection. A bookmark for
    /// the old directory cannot authorize access to the new location.
    @discardableResult
    public func relink(_ project: Project, to folder: URL, bookmark: Data? = nil) throws -> Project {
        guard !project.isVirtual else { throw Failure.invalidPath }
        let directory = try Self.package(folder)
        return try db.transaction(.immediate) { tx in
            let current = try Self.current(project, in: tx)
            if let other = try Self.locate(directory.url.path, in: tx), other.id != current.id {
                throw Failure.duplicate
            }
            try Self.checkOwner(directory.identity, allowing: current.id, in: tx)
            let automatic = Self.same(current.name, current.directory?.lastPathComponent)
            let name = automatic ? directory.url.lastPathComponent : current.name
            let unchanged = Self.same(current.path, directory.url.path)
                && Self.matches(current.directoryIdentity, directory.identity)
            let grant = bookmark ?? (unchanged ? current.bookmark : nil)
            return try Self.update(current, path: directory.url.path, identity: directory.identity,
                                   name: name, bookmark: grant, in: tx)
        }
    }

    /// Forget the reference only. This must work even after a folder has
    /// disappeared or the user has withdrawn permission to read it.
    public func remove(_ project: Project) throws {
        try db.transaction(.immediate) { tx in
            _ = try Self.current(project, in: tx)
            let snapshot = try Self.read(tx)
            if snapshot.selection == project.id,
               let index = snapshot.projects.firstIndex(where: { $0.id == project.id }) {
                let next = snapshot.projects.dropFirst(index + 1).first ?? snapshot.projects.prefix(index).last
                try Self.focus(next?.id, in: tx)
            }
            guard try tx.run("DELETE FROM projects WHERE id = ?", project.id) == 1 else { throw Failure.corrupt }
        }
    }
}

private extension ProjectLibrary {
    static func package(_ folder: URL, matching expected: Project? = nil) throws -> (url: URL, identity: String?) {
        let (directory, identity) = try reference(folder, matching: expected)
        do {
            guard try directory.manifest() != nil else { throw Failure.notPackage }
        } catch ProjectError.unsafeFile { throw Failure.notPackage }
        return (directory.url, identity)
    }

    static func persistentIdentity(_ directory: PackageDirectory) throws -> String? {
        // st_dev identifies a live mount and can change across restarts. Keep
        // it in PackageDirectory's handle checks only. The remaining fields
        // are the inode and, on Darwin, the exact birth timestamp.
        let live = directory.identity.split(separator: ":", maxSplits: 1)
        guard live.count == 2 else { return nil }
        #if os(Linux)
        var seconds: Int64 = 0
        var nanoseconds: UInt32 = 0
        guard shaker_directory_birth(directory.url.path, &seconds, &nanoseconds) != 0 else { return nil }
        try directory.check()
        return "linux:\(live[1]):\(seconds):\(nanoseconds)"
        #elseif canImport(Darwin)
        // Without a volume UUID or birth time the same path and inode may
        // refer to a different directory. Require an explicit choice again.
        var url = directory.url
        url.removeCachedResourceValue(forKey: .volumeUUIDStringKey)
        guard !directory.identity.hasSuffix(":0:0"),
              let value = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
              let volume = UUID(uuidString: value) else { return nil }
        try directory.check()
        return "\(volume.uuidString):\(live[1])"
        #else
        return nil
        #endif
    }

    /// Build 6 stored device:inode:seconds:nanoseconds. Only a numeric device
    /// can be replaced. Once upgraded, a different volume must never match.
    static func matches(_ stored: String?, _ identity: String?) -> Bool {
        guard let stored, let identity else { return false }
        if stored == identity { return true }
        let old = stored.split(separator: ":", omittingEmptySubsequences: false)
        let new = identity.split(separator: ":", omittingEmptySubsequences: false)
        guard old.count == 4, new.count == 4, old.dropFirst() == new.dropFirst(),
              Int32(old[0]) != nil || UInt64(old[0]) != nil else { return false }
        #if os(Linux)
        return new[0] == "linux"
        #elseif canImport(Darwin)
        return UUID(uuidString: String(new[0])) != nil
        #else
        return false
        #endif
    }

    static func reference(_ folder: URL, matching expected: Project?) throws -> (PackageDirectory, String?) {
        if let expected, expected.directoryIdentity == nil { throw Failure.changedFolder }
        do {
            guard let directory = try PackageDirectory(opening: folder, matching: expected?.path) else {
                throw expected == nil ? Failure.notPackage : Failure.changedFolder
            }
            let identity = try persistentIdentity(directory)
            if let expected, !matches(expected.directoryIdentity, identity) { throw Failure.changedFolder }
            return (directory, identity)
        } catch ProjectError.unsafeFile { throw Failure.invalidPath }
    }

    static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.utf8.elementsEqual(rhs.utf8)
    }

    static func label(_ value: String) -> Bool {
        !value.utf8.contains(0) && value.contains { !$0.isWhitespace }
    }

    // The old native store also used short opaque IDs before UUIDs.
    static func validID(_ id: String) -> Bool {
        (1...255).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func relative(_ value: String) -> Bool {
        // Filesystems split path bytes even when a combining character
        // makes the slash part of a longer Swift Character.
        label(value) && !value.utf8.contains(92) && !value.utf8.contains(58) &&
            value.utf8.split(separator: 47, omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8)
            }
    }

    static func validCursor(_ executable: String?, _ product: String?, _ source: String?) -> Bool {
        (executable.map(label) ?? true) && (product.map(label) ?? true) && (source.map(relative) ?? true)
    }

    static func prepare(_ db: Database) throws {
        try db.execute("PRAGMA foreign_keys = ON; PRAGMA trusted_schema = OFF; PRAGMA secure_delete = ON")
        try db.transaction(.immediate) { tx in
            let application = try tx.query("PRAGMA application_id") { $0.int(0) }.first
            let version = try tx.query("PRAGMA user_version") { $0.int(0) }.first
            if application == 0 && version == 0 {
                let tables = try tx.query("SELECT count(*) FROM sqlite_master") { $0.int(0) }
                guard tables == [0] else { throw Failure.incompatibleDatabase }
                try tx.execute("""
                    CREATE TABLE projects (
                        position INTEGER PRIMARY KEY,
                        id TEXT NOT NULL UNIQUE,
                        name TEXT NOT NULL,
                        path TEXT NOT NULL,
                        virtual INTEGER NOT NULL CHECK(virtual IN (0, 1)),
                        directory_id TEXT CHECK(directory_id IS NULL OR virtual = 0),
                        bookmark BLOB,
                        executable TEXT,
                        product TEXT,
                        source TEXT,
                        revision INTEGER NOT NULL DEFAULT 1 CHECK(revision > 0),
                        UNIQUE(virtual, path)
                    );
                    CREATE TABLE library_state (
                        singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
                        selection TEXT REFERENCES projects(id)
                    );
                    INSERT INTO library_state(singleton) VALUES (1);
                    PRAGMA application_id = 0x53484B52;
                    PRAGMA user_version = 2;
                    """)
            } else {
                guard application == 0x53484B52, version == 1 || version == 2 else { throw Failure.incompatibleDatabase }
                let integrity = try tx.query("PRAGMA quick_check(1)") { $0.text(0) }
                guard integrity == ["ok"] else { throw Failure.corrupt }
                if version == 1 {
                    // Upgrading must not resolve bookmarks, touch old paths or
                    // adopt replacement folders without an explicit choice.
                    try tx.execute("""
                        ALTER TABLE projects ADD COLUMN directory_id TEXT CHECK(directory_id IS NULL OR virtual = 0);
                        PRAGMA user_version = 2;
                        """)
                }
                _ = try read(tx)
            }
        }
    }

    static var columns: String {
        "SELECT id, name, path, virtual, bookmark, executable, product, source, revision, directory_id FROM projects"
    }

    static func decode(_ row: Row) throws -> Project {
        guard let id = row.value(0).text, validID(id),
              let name = row.value(1).text, label(name),
              let path = row.value(2).text, label(path),
              let flag = row.value(3).int, flag == 0 || flag == 1,
              let revision = row.value(8).int, revision > 0 else { throw Failure.corrupt }
        let virtual = flag == 1
        let bytes = row.value(4).blob
        let identity = row.value(9).text
        guard row.isNull(4) || (!virtual && bytes != nil),
              row.isNull(9) || (!virtual && identity.map(label) == true),
              virtual ? relative(path) : same(URL(fileURLWithPath: path, isDirectory: true).path, path)
        else { throw Failure.corrupt }
        let executable = row.value(5).text
        let product = row.value(6).text
        let source = row.value(7).text
        guard row.isNull(5) || executable != nil, row.isNull(6) || product != nil, row.isNull(7) || source != nil,
              validCursor(executable, product, source) else { throw Failure.corrupt }
        return Project(id: id, name: name, path: path, isVirtual: virtual, directoryIdentity: identity,
                       bookmark: bytes.map { Data($0) },
                       executable: executable, product: product, source: source, revision: revision)
    }

    static func read(_ tx: Connection) throws -> Snapshot {
        let projects = try tx.query(columns + " ORDER BY position", row: decode)
        let state = try tx.query("SELECT selection FROM library_state WHERE singleton = 1") { $0.value(0) }
        guard state.count == 1, state[0].isNull || projects.contains(where: { $0.id == state[0].text })
        else { throw Failure.corrupt }
        return Snapshot(projects: projects, selection: state[0].text)
    }

    static func locate(_ path: String, in tx: Connection) throws -> Project? {
        try tx.query(columns + " WHERE virtual = 0 AND path = ?", path, row: decode).first
    }

    static func checkOwner(_ identity: String?, allowing id: String?, in tx: Connection) throws {
        guard let identity else { return }
        let rows = try tx.query("SELECT id, directory_id FROM projects WHERE directory_id IS NOT NULL") {
            ($0.text(0), $0.text(1))
        }
        guard !rows.contains(where: { $0.0 != id && matches($0.1, identity) }) else { throw Failure.duplicate }
    }

    static func find(_ id: String, in tx: Connection) throws -> Project {
        guard let project = try tx.query(columns + " WHERE id = ?", id, row: decode).first else { throw Failure.missing }
        return project
    }

    /// A window may still hold its build 6 value after a verified reopen.
    /// Accept that one-way representation change only at the same revision.
    static func current(_ expected: Project, in tx: Connection) throws -> Project {
        let stored = try find(expected.id, in: tx)
        guard stored.id == expected.id, stored.revision == expected.revision, stored.isVirtual == expected.isVirtual,
              stored.bookmark == expected.bookmark, same(stored.name, expected.name),
              same(stored.path, expected.path), same(stored.source, expected.source),
              same(stored.executable, expected.executable), same(stored.product, expected.product),
              stored.directoryIdentity == expected.directoryIdentity
                || matches(expected.directoryIdentity, stored.directoryIdentity)
        else { throw Failure.conflict }
        return stored
    }

    static func focus(_ id: String?, in tx: Connection) throws {
        guard try tx.run("UPDATE library_state SET selection = ? WHERE singleton = 1", id) == 1
        else { throw Failure.corrupt }
    }

    static func update(_ old: Project, path: String, identity: String?, name: String,
                       bookmark: Data?, in tx: Connection) throws -> Project {
        if same(path, old.path), same(name, old.name), bookmark == old.bookmark {
            if identity == old.directoryIdentity { return old }
            // A representation-only upgrade neither renews a grant nor
            // invalidates the snapshot a caller will use for remember().
            if matches(old.directoryIdentity, identity) {
                guard try tx.run("UPDATE projects SET directory_id = ? WHERE id = ?", identity, old.id) == 1
                else { throw Failure.corrupt }
                return try find(old.id, in: tx)
            }
        }
        guard try tx.run("""
            UPDATE projects SET path = ?, directory_id = ?, name = ?, bookmark = ?, revision = revision + 1 WHERE id = ?
            """, path, identity, name, bookmark.map { Array($0) }, old.id) == 1 else { throw Failure.corrupt }
        return try find(old.id, in: tx)
    }
}
