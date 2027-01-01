import Foundation

/// Read public Swift source by Git object ID. No checkout, local file or build step is involved.
public struct DependencyBrowser: Sendable {
    public struct Pin: Hashable, Identifiable, Sendable {
        public let repository: String
        public let version: String
        public var id: String { repository + "@" + version }

        public init?(_ dependency: PackageSummary.Dependency) {
            guard let release = dependency.exactRelease else { return nil }
            self.init(url: release.url, version: release.version)
        }

        public init?(url: String, version: String) {
            let prefix = "https://github.com/"
            guard url.utf8.starts(with: prefix.utf8), url.utf8.count <= 180, url.utf8.allSatisfy({ $0 < 128 }),
                  version.utf8.count <= 128, Self.isVersion(version) else { return nil }
            let path = url.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
            guard path.count == 2 else { return nil }
            let owner = path[0]
            let name = path[1].hasSuffix(".git") ? path[1].dropLast(4) : path[1]
            guard (1...39).contains(owner.count), (1...100).contains(name.count),
                  owner.first != "-", owner.last != "-", name.first != ".",
                  owner.allSatisfy(Self.isIdentifier),
                  name.allSatisfy({ Self.isIdentifier($0) || $0 == "_" || $0 == "." })
            else { return nil }
            self.repository = owner + "/" + name
            self.version = version
        }

        private static func isIdentifier(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber || character == "-")
        }

        private static func isVersion(_ value: String) -> Bool {
            let parts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
            guard numbers.count == 3, numbers.allSatisfy({ number in
                !number.isEmpty && (number == "0" || number.first != "0")
                    && number.allSatisfy { $0.isASCII && $0.isNumber }
            }) else { return false }
            return parts.count == 1 || parts[1].split(separator: ".", omittingEmptySubsequences: false)
                .allSatisfy { part in
                    !part.isEmpty && part.allSatisfy(isIdentifier)
                        && !(part.count > 1 && part.first == "0" && part.allSatisfy(\.isNumber))
                }
        }
    }

    public struct Index: Sendable {
        public let pin: Pin
        public let commit: String
        public let items: [ProjectTreeItem]
        fileprivate let files: [String: Entry]

        public func path(for item: ProjectTreeItem) -> String? { files[item.id]?.path }

        /// A search lists files directly, preserving the outline's ordering.
        /// Match repository paths, never the virtual ID's release and commit.
        public func matchingSources(_ query: String) -> [ProjectTreeItem] {
            var matches = [ProjectTreeItem]()
            func visit(_ nodes: [ProjectTreeItem]) {
                for node in nodes {
                    if let children = node.children { visit(children) }
                    else if let path = path(for: node), query.isEmpty || path.localizedStandardContains(query) {
                        matches.append(node)
                    }
                }
            }
            visit(items)
            return matches
        }
    }

    public enum Failure: LocalizedError, Equatable {
        case unavailable, tooLarge, invalid, noSources, notText, response(Int)

        public var errorDescription: String? {
            switch self {
            case .unavailable: "This release is unavailable on public GitHub."
            case .tooLarge: "This response exceeds the dependency browser’s size limit."
            case .invalid: "GitHub returned an incomplete or inconsistent release."
            case .noSources: "This release contains no browsable Swift sources."
            case .notText: "This file is not UTF-8 Swift source."
            case .response(let status): "GitHub returned HTTP \(status). Try again later."
            }
        }
    }

    public typealias Download = @Sendable (URL, Int) async throws -> Data
    private let download: Download
    public init() { download = DependencyBrowserHTTP.read }
    public init(download: @escaping Download) { self.download = download }

    private struct Object: Decodable {
        let sha: String
        let type: String
    }
    private struct Reference: Decodable {
        let ref: String
        let object: Object
    }
    private struct Tag: Decodable {
        let sha: String
        let tag: String
        let object: Object
    }
    private struct Commit: Decodable {
        struct Root: Decodable { let sha: String }
        let sha: String
        let tree: Root
    }
    private struct Tree: Decodable {
        let sha: String
        let truncated: Bool
        let tree: [Entry]
    }
    fileprivate struct Entry: Decodable, Sendable {
        let path, mode, type, sha: String
        let size: Int?
    }
    private struct Blob: Decodable {
        let sha, encoding, content: String
        let size: Int
    }

    private func request<T: Decodable>(_ pin: Pin, _ endpoint: String, limit: Int = 262_144) async throws -> T {
        try Task.checkCancellation()
        // Neither the clone URL nor any URLs returned by the API are network destinations.
        guard let url = URL(string: "https://api.github.com/repos/\(pin.repository)/git/\(endpoint)")
        else { throw Failure.invalid }
        let data = try await download(url, limit)
        try Task.checkCancellation()
        guard data.count <= limit else { throw Failure.tooLarge }
        guard let result = try? JSONDecoder().decode(T.self, from: data) else { throw Failure.invalid }
        return result
    }

    private func validID(_ id: String) -> Bool {
        id.utf8.count == 40 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func release(_ pin: Pin) async throws -> String {
        var tag = pin.version
        let ref: Reference
        do { ref = try await request(pin, "ref/tags/" + tag) }
        catch Failure.response(404) {
            tag = "v" + pin.version
            do { ref = try await request(pin, "ref/tags/" + tag) }
            catch Failure.response(404) { throw Failure.unavailable }
        }
        guard ref.ref == "refs/tags/" + tag, validID(ref.object.sha) else { throw Failure.invalid }
        var target = ref.object
        if target.type == "tag" {
            let annotation: Tag = try await request(pin, "tags/" + target.sha)
            guard annotation.sha == target.sha, annotation.tag == tag else { throw Failure.invalid }
            target = annotation.object
        }
        guard target.type == "commit", validID(target.sha) else { throw Failure.invalid }
        return target.sha
    }

    /// Call only in response to a user's download request. List names before downloading a file.
    public func fetch(_ pin: Pin) async throws -> Index {
        let id = try await release(pin)
        let commit: Commit = try await request(pin, "commits/" + id)
        guard commit.sha == id, validID(commit.tree.sha) else { throw Failure.invalid }
        let tree: Tree = try await request(pin, "trees/\(commit.tree.sha)?recursive=1", limit: 12 * 1_024 * 1_024)
        guard tree.sha == commit.tree.sha, !tree.truncated else { throw Failure.invalid }
        guard tree.tree.count <= 40_000 else { throw Failure.tooLarge }

        let prefix = "/Dependencies/\(pin.id)/\(id)/"
        var files = [String: Entry]()
        var components = 0
        for entry in tree.tree where entry.type == "blob" && ["100644", "100755"].contains(entry.mode)
            && entry.path.hasSuffix(".swift") {
            let path = entry.path
            let parts = path.utf8.split(separator: 47, maxSplits: 65, omittingEmptySubsequences: false)
            components += parts.count
            guard components <= 100_000 else { throw Failure.tooLarge }
            guard path.utf8.count <= 1_024, parts.count <= 65,
                  parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) }),
                  !path.utf8.contains(92), path.rangeOfCharacter(from: .controlCharacters) == nil,
                  validID(entry.sha), let size = entry.size, size >= 0,
                  files.updateValue(entry, forKey: prefix + path) == nil else { throw Failure.invalid }
        }
        guard !files.isEmpty else { throw Failure.noSources }
        let items = ProjectTreeItem.dependencyTree(paths: files.values.map(\.path), prefix: prefix)
        return Index(pin: pin, commit: id, items: items, files: files)
    }

    /// A file selection must belong to this exact release. Request only its immutable blob ID.
    public func source(for item: ProjectTreeItem, in index: Index) async throws -> String {
        guard item.isDependency, item.children == nil, let file = index.files[item.id], let size = file.size
        else { throw Failure.invalid }
        guard size <= 1_048_576 else { throw Failure.tooLarge }
        let blob: Blob = try await request(index.pin, "blobs/" + file.sha, limit: 2 * 1_024 * 1_024)
        guard blob.sha == file.sha, blob.encoding == "base64", blob.size == size,
              let data = Data(base64Encoded: blob.content.replacingOccurrences(of: "\n", with: "")),
              data.count == size else { throw Failure.invalid }
        guard let source = String(data: data, encoding: .utf8), !source.utf8.contains(0)
        else { throw Failure.notText }
        return source
    }
}
