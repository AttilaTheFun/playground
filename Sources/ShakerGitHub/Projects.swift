import Foundation

private func matches(_ string: String, _ pattern: String) -> Bool {
  string.range(of: "\\A" + pattern + "\\z", options: .regularExpression) != nil
}

public struct GitHubProject: Sendable, Equatable {
  public let repository: String
  public let branch: String
  public let path: String

  public init(repository: String, branch: String, path: String) throws {
    let components = path.split(separator: "/", omittingEmptySubsequences: false)
    guard matches(repository, #"[A-Za-z0-9_-]{1,100}/[A-Za-z0-9_.-]{1,100}"#),
      ![".", ".."].contains(repository.split(separator: "/").last),
      matches(branch, #"[A-Za-z0-9_][A-Za-z0-9_/.-]{0,254}"#),
      !branch.contains(".."), !branch.contains("//"), !branch.hasSuffix("/"),
      path.utf8.count <= 1024,
      path.lowercased().hasSuffix(".swift") || path.lowercased().hasSuffix(".shaker"),
      components.allSatisfy({ item in
        !item.isEmpty && !item.hasPrefix(".") && item.utf8.count <= 255
          && item.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || " _-.".unicodeScalars.contains($0)
          }
      })
    else { throw GitHubError.invalidLocation }
    self.repository = repository
    self.branch = branch
    self.path = path
  }

  fileprivate func endpoint(reading: Bool) throws -> URL {
    var parts = URLComponents()
    parts.scheme = "https"
    parts.host = "api.github.com"
    parts.path = "/repos/\(repository)/contents/\(path)"
    if reading { parts.queryItems = [URLQueryItem(name: "ref", value: branch)] }
    guard let url = parts.url else { throw GitHubError.invalidLocation }
    return url
  }
}

public struct GitHubRevision: Sendable {
  public let project: GitHubProject
  public let blob: String
  public let content: Data

  fileprivate init(project: GitHubProject, blob: String, content: Data) throws {
    guard matches(blob, "[0-9a-f]{40}") else { throw GitHubError.invalidResponse }
    try Self.validate(content)
    self.project = project
    self.blob = blob
    self.content = content
  }

  fileprivate static func validate(_ bytes: Data) throws {
    guard (1...1_000_000).contains(bytes.count), String(data: bytes, encoding: .utf8) != nil
    else { throw GitHubError.invalidSource }
  }
}

/// Capture the exact text shown in the share sheet. A later edit must
/// never replace the reviewed bytes while the sheet is open.
public struct GistPreview: Sendable {
  public let source: String
  public var byteCount: Int { source.utf8.count }

  public init(source: String) throws {
    guard (1...65536).contains(source.utf8.count), !source.contains("\0")
    else { throw GitHubError.invalidSource }
    self.source = source
  }
}

public struct PublishedGist: Sendable {
  public let id: String
  public let revision: String
  public var fragment: String { "#gist=\(id)/\(revision)" }
}

extension GitHubAccount {
  public func open(_ project: GitHubProject) async throws -> GitHubRevision {
    struct File: Decodable {
      let type, path, sha, encoding, content: String
      let size: Int
    }
    let file: File = try await api(project.endpoint(reading: true))
    guard file.type == "file", file.path.utf8.elementsEqual(project.path.utf8),
      file.encoding == "base64",
      let bytes = Data(base64Encoded: file.content.replacingOccurrences(of: "\n", with: "")),
      bytes.count == file.size
    else { throw GitHubError.invalidResponse }
    return try GitHubRevision(project: project, blob: file.sha, content: bytes)
  }

  /// Only the project file is sent. Omit sha for a brand new file, so
  /// an unexpected existing file is refused by GitHub.
  public func create(_ project: GitHubProject, content: Data) async throws -> GitHubRevision {
    try await write(project, content: content, replacing: nil)
  }

  public func save(_ revision: GitHubRevision, content: Data) async throws -> GitHubRevision {
    try await write(revision.project, content: content, replacing: revision.blob)
  }

  public func save(_ project: GitHubProject, replacing blob: String, content: Data) async throws
    -> GitHubRevision
  {
    guard matches(blob, "[0-9a-f]{40}") else { throw GitHubError.invalidLocation }
    return try await write(project, content: content, replacing: blob)
  }

  private func write(_ project: GitHubProject, content: Data, replacing blob: String?) async throws
    -> GitHubRevision
  {
    struct Result: Decodable {
      struct File: Decodable { let sha, path: String }
      let content: File
    }
    try GitHubRevision.validate(content)
    var payload = [
      "message": "Save \(project.path) from Shaker", "branch": project.branch,
      "content": content.base64EncodedString(),
    ]
    payload["sha"] = blob
    let result: Result = try await api(
      project.endpoint(reading: false), method: "PUT",
      body: JSONEncoder().encode(payload))
    guard result.content.path.utf8.elementsEqual(project.path.utf8) else {
      throw GitHubError.invalidResponse
    }
    return try GitHubRevision(project: project, blob: result.content.sha, content: content)
  }

  /// A secret Gist is accessible to anyone with the link. Do not call
  /// GitHub until the person explicitly approves this particular copy.
  public func publish(_ preview: GistPreview, confirm: @Sendable (GistPreview) async -> Bool)
    async throws -> PublishedGist?
  {
    struct Response: Decodable {
      struct Commit: Decodable { let version: String }
      let id: String
      let history: [Commit]
    }
    guard await confirm(preview) else { return nil }
    let payload = try JSONSerialization.data(withJSONObject: [
      "public": false, "files": ["Main.swift": ["content": preview.source]],
    ])
    let response: Response = try await api(
      URL(string: "https://api.github.com/gists")!, method: "POST", body: payload)
    guard matches(response.id, "[a-f0-9]{5,64}"), let revision = response.history.first?.version,
      matches(revision, "[a-f0-9]{40}")
    else { throw GitHubError.invalidResponse }
    return PublishedGist(id: response.id, revision: revision)
  }
}
