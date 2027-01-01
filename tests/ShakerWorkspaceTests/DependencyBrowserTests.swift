import Foundation
import ShakerWorkspace
import Testing

private let repository = "https://github.com/example/Library.git"
private let version = "1.2.3"
private let commit = String(repeating: "a", count: 40)
private let tree = String(repeating: "b", count: 40)
private let file = String(repeating: "c", count: 40)
private let tag = String(repeating: "d", count: 40)
private let origin = "https://api.github.com/repos/example/Library/git/"
private let source = "let value = 9.81\n"

private func entry(_ path: String, mode: String = "100644", size: Int = source.utf8.count) -> String {
    """
    {"path":"\(path)","type":"blob","mode":"\(mode)","sha":"\(file)","size":\(size)}
    """
}

private actor Repository {
    var requests: [String] = []
    let entries: String
    let truncated: Bool
    let actualCommit: String
    let payload: Data

    init(
        entries: String = entry("Sources/Core/Gravity.swift"),
        truncated: Bool = false, actualCommit: String = commit, payload: Data = Data(source.utf8)
    ) {
        self.entries = entries
        self.truncated = truncated
        self.actualCommit = actualCommit
        self.payload = payload
    }

    func read(_ url: URL, _ limit: Int) throws -> Data {
        let path = url.absoluteString
        requests.append(path)
        let json: String
        switch path {
        case origin + "ref/tags/1.2.3":
            throw DependencyBrowser.Failure.response(404)
        case origin + "ref/tags/v1.2.3":
            json = """
            {"ref":"refs/tags/v1.2.3","object":{"type":"tag","sha":"\(tag)","url":"https://example.invalid"}}
            """
        case origin + "tags/" + tag:
            json = """
            {"sha":"\(tag)","tag":"v1.2.3","object":{"type":"commit","sha":"\(commit)"}}
            """
        case origin + "commits/" + commit:
            json = """
            {"sha":"\(actualCommit)","tree":{"sha":"\(tree)"}}
            """
        case origin + "trees/" + tree + "?recursive=1":
            json = """
            {"sha":"\(tree)","truncated":\(truncated),"tree":[\(entries)]}
            """
        case origin + "blobs/" + file:
            json = """
            {"sha":"\(file)","size":\(payload.count),"encoding":"base64","content":"\(payload.base64EncodedString())"}
            """
        default:
            Issue.record("Unexpected dependency request")
            throw DependencyBrowser.Failure.invalid
        }
        return Data(json.utf8)
    }

    nonisolated var browser: DependencyBrowser {
        DependencyBrowser { url, limit in try await self.read(url, limit) }
    }
}

@Test func onlyExactPublicGitHubReleasesOfferDownloads() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let text = """
    import PackageDescription
    let package = Package(name: "Example", dependencies: [
        .package(url: "\(repository)", exact: "1.2.3"),
        .package(url: "https://github.com/example/Other", from: "1.2.3"),
        .package(url: "https://example.invalid/org/Remote", exact: "1.2.3"),
        .package(name: "Local", path: "../Private"),
    ], targets: [
        .target(name: "App", dependencies: [.product(name: "Core", package: "Library")])
    ])
    """
    try Data(text.utf8).write(to: root.appendingPathComponent("Package.swift"))
    let folder = try #require(try SwiftPackageFolder(opening: root))
    let summary = try #require(folder.summary)
    let items = ProjectTreeItem.tree(paths: folder.paths, summary: summary)
    let releases = items.flatMap { $0.children ?? [] }.compactMap(\.dependencyPin)
    #expect(releases.map(\.id) == ["example/Library@1.2.3"])
    let filtered = ProjectTreeItem.filtered(items, filter: "Core")
    #expect(filtered.first?.children?.first?.dependencyPin == releases.first)
    #expect(!String(decoding: try JSONEncoder().encode(summary), as: UTF8.self).contains("github.com"))
}

@Test func invalidURLsAndUnpinnedVersionsNeverReachGitHub() {
    for url in [
        "http://github.com/org/repo", "https://github.com.invalid/org/repo",
        "https://github.com/org/repo#branch", "https://github.com/org/../repo",
        "https://github.com/org/repo%2Finput", "https://user@github.com/org/repo",
        "https://github.com/org/.git", "https://github.com/org/repo?name=other",
    ] {
        #expect(DependencyBrowser.Pin(url: url, version: version) == nil)
    }
    for bad in ["", "main", "v1.0.0", "1.02.3", "1.2.3-01", "1.2.3.4", "1.2.3/../branch"] {
        #expect(DependencyBrowser.Pin(url: repository, version: bad) == nil)
    }
    #expect(DependencyBrowser.Pin(url: repository, version: "1.2.3-rc.1") != nil)
}

@Test func readOnlyTreeFetchesOnlyTheSelectedFileByBlob() async throws {
    let server = Repository(entries: [
        entry("Sources/Core/Gravity.swift"), entry("Package.swift"),
        entry("Link.swift", mode: "120000"), entry("Asset.png"),
    ].joined(separator: ","))
    let pin = try #require(DependencyBrowser.Pin(url: repository, version: version))
    let browser = server.browser
    #expect(await server.requests.isEmpty)
    let index = try await browser.fetch(pin)
    #expect(index.commit == commit)
    #expect(index.items.count == 2)
    #expect(await server.requests.count == 5)
    let sources = try #require(index.items.first { $0.name == "Sources" })
    let gravity = try #require(sources.children?.first?.children?.first)
    #expect(gravity.isDependency && !gravity.isSource && !gravity.isResource)
    #expect(gravity.id.hasPrefix("/"))
    #expect(index.path(for: gravity) == "Sources/Core/Gravity.swift")
    #expect(index.matchingSources("core/grav") == [gravity])
    #expect(index.matchingSources(".swift").map(\.name) == ["Package.swift", "Gravity.swift"])
    #expect(index.matchingSources(commit).isEmpty)
    #expect(index.matchingSources("Library").isEmpty)
    #expect(await server.requests.count == 5)
    #expect(try await browser.source(for: gravity, in: index) == source)
    #expect(await server.requests.last == origin + "blobs/" + file)
    await #expect(throws: DependencyBrowser.Failure.invalid) {
        try await browser.source(for: sources, in: index)
    }
    #expect(await server.requests.count == 6)
}

@Test func rejectsUntrustedPathsPartialListingsAndWrongCommits() async throws {
    let pin = try #require(DependencyBrowser.Pin(url: repository, version: version))
    for server in [
        Repository(entries: entry("../Outside.swift")), Repository(entries: entry("/Root.swift")),
        Repository(entries: entry("Name//File.swift")), Repository(entries: entry("A\\\\B.swift")),
        Repository(entries: entry("Copy.swift") + "," + entry("Copy.swift")),
        Repository(truncated: true), Repository(actualCommit: tree),
    ] {
        await #expect(throws: DependencyBrowser.Failure.invalid) {
            try await server.browser.fetch(pin)
        }
    }
}

@Test func filesAreSizeLimitedAndRequireValidText() async throws {
    let pin = try #require(DependencyBrowser.Pin(url: repository, version: version))
    let huge = Repository(entries: entry("Big.swift", size: 1_048_577))
    let index = try await huge.browser.fetch(pin)
    let item = try #require(index.items.first)
    await #expect(throws: DependencyBrowser.Failure.tooLarge) {
        try await huge.browser.source(for: item, in: index)
    }
    #expect(await huge.requests.count == 5)
    let binary = Repository(entries: entry("Data.swift", size: 1), payload: Data([0xff]))
    let other = try await binary.browser.fetch(pin)
    let data = try #require(other.items.first)
    await #expect(throws: DependencyBrowser.Failure.notText) {
        try await binary.browser.source(for: data, in: other)
    }
    await #expect(throws: DependencyBrowser.Failure.invalid) {
        try await binary.browser.source(for: item, in: other)
    }
}
