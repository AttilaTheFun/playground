import Foundation
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
#if SWIFT_PACKAGE
  @testable import ShakerGitHub
#endif

private let device =
  #"{"device_code":"device-private","verification_uri":"https://github.com/login/device","user_code":"ABCD-2345","expires_in":900,"interval":5}"#
private let allowed =
  #"{"access_token":"token-private","token_type":"bearer","refresh_token":"not-needed"}"#
private let user = #"{"login":"rider"}"#
private let hash = String(repeating: "a", count: 40)

private actor Script {
  private var replies: [(Int, String)]
  private(set) var requests: [URLRequest] = []
  private(set) var waits: [Int] = []

  init(_ replies: [(Int, String)]) { self.replies = replies }

  private func send(_ request: URLRequest) throws -> (Int, Data) {
    requests.append(request)
    guard !replies.isEmpty else { throw GitHubError.offline }
    let (code, body) = replies.removeFirst()
    return (code, Data(body.utf8))
  }

  private func wait(_ seconds: Int) { waits.append(seconds) }

  nonisolated func signIn() async throws -> GitHubAccount {
    let transport = Transport(send: { try await self.send($0) }, sleep: { await self.wait($0) })
    return try await GitHubAccount.signIn(clientID: "Iv1.test", transport: transport) { prompt in
      #expect(prompt.code == "ABCD-2345")
      #expect(prompt.verificationURL.absoluteString == "https://github.com/login/device")
    }
  }
}

@Test func authorizationAndSignOut() async throws {
  let server = Script([
    (200, device), (200, #"{"error":"authorization_pending"}"#),
    (200, #"{"error":"slow_down","interval":12}"#), (200, allowed), (200, user),
  ])
  let account = try await server.signIn()
  #expect(account.login == "rider")
  #expect(await server.waits == [5, 5, 12])
  let requests = await server.requests
  #expect(requests.count == 5)
  for request in requests {
    let url = try #require(request.url)
    #expect(url.query == nil)
    let auth = request.value(forHTTPHeaderField: "Authorization")
    if url.host == "github.com" {
      #expect(auth == nil)
      #expect(request.httpMethod == "POST")
    } else {
      #expect(url.absoluteString == "https://api.github.com/user")
      #expect(auth == "Bearer token-private")
    }
  }
  await account.signOut()
  let project = try GitHubProject(repository: "rider/home", branch: "main", path: "Main.swift")
  await #expect(throws: GitHubError.expired) { try await account.open(project) }
  #expect(await server.requests.count == 5)
}

@Test func authorizationStopsOnRefusalOrTimeout() async {
  let denied = Script([(200, device), (200, #"{"error":"access_denied"}"#)])
  await #expect(throws: GitHubError.denied) { try await denied.signIn() }
  let expired = Script([(200, device.replacingOccurrences(of: "900", with: "4"))])
  await #expect(throws: GitHubError.expired) { try await expired.signIn() }
  let redirect = Script([(302, "")])
  await #expect(throws: GitHubError.rejected(302)) { try await redirect.signIn() }
  let wrongSite = Script([(200, device.replacingOccurrences(of: "github.com", with: "example.org"))]
  )
  await #expect(throws: GitHubError.invalidResponse) { try await wrongSite.signIn() }
  #expect(await wrongSite.requests.count == 1)
}

@Test func branchAndBlobArePinned() async throws {
  let path = "Games/Après Ski/Main.swift"
  let project = try GitHubProject(repository: "rider/home", branch: "feature/edits", path: path)
  let created = #"{"content":{"sha":"\#(hash)","path":"\#(path)"}}"#
  let server = Script([
    (200, device), (200, allowed), (200, user), (201, created),
    (
      200,
      #"{"path":"\#(path)","type":"file","sha":"\#(hash)","size":2,"encoding":"base64","content":"aGk=\n"}"#
    ),
    (409, ""), (422, ""), (200, created),
  ])
  let account = try await server.signIn()
  let original = Data("hi".utf8)
  let edited = Data("hello".utf8)
  _ = try await account.create(project, content: original)
  let revision = try await account.open(project)
  #expect(revision.content == original)
  await #expect(throws: GitHubError.conflict) { try await account.save(revision, content: edited) }
  await #expect(throws: GitHubError.conflict) { try await account.create(project, content: edited) }
  #expect(revision.content == original)
  let updated = try await account.save(revision, content: edited)
  #expect(updated.content == edited)
  let calls = await server.requests
  #expect(calls.count == 8)
  for (i, call) in calls.enumerated().dropFirst(3) {
    let url = try #require(call.url)
    #expect(url.host == "api.github.com")
    #expect(url.path == "/repos/rider/home/contents/" + path)
    if i == 4 {
      #expect(url.query == "ref=feature/edits")
      #expect(call.httpMethod == "GET")
    } else {
      #expect(call.httpMethod == "PUT")
      let body = try #require(call.httpBody)
      let payload = try JSONDecoder().decode([String: String].self, from: body)
      #expect(payload["branch"] == project.branch)
      #expect(payload["sha"] == ((i == 3 || i == 6) ? nil : hash))
      #expect(payload["content"] == (i == 3 ? original : edited).base64EncodedString())
    }
  }
}

@Test func gistRequiresPreviewAndIncludesOnlyReviewedSource() async throws {
  let server = Script([
    (200, device), (200, allowed), (200, user),
    (201, #"{"id":"abcdef","history":[{"version":"\#(hash)"}]}"#),
  ])
  let account = try await server.signIn()
  let preview = try GistPreview(source: "let snow = \"❄\"")
  let cancelled = try await account.publish(preview) { _ in false }
  #expect(cancelled == nil)
  #expect(await server.requests.count == 3)
  let published = try await account.publish(preview) { $0.source == preview.source }
  #expect(published?.fragment == "#gist=abcdef/" + hash)
  let calls = await server.requests
  let last = try #require(calls.last)
  #expect(last.url?.absoluteString == "https://api.github.com/gists")
  let body = try #require(last.httpBody)
  let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
  #expect(payload["public"] as? Bool == false)
  #expect(
    payload["files"] as? [String: [String: String]] == ["Main.swift": ["content": preview.source]])
}

@Test func rejectsNonProjectPathsAndOversizedShares() {
  for path in [
    "../Main.swift", "/Main.swift", "a//Main.swift", "a%2fb.swift", "x?ref=z.swift", "a.sh",
    ".git/Main.swift",
  ] {
    #expect(throws: GitHubError.invalidLocation) {
      try GitHubProject(repository: "rider/home", branch: "main", path: path)
    }
  }
  #expect(throws: GitHubError.invalidSource) {
    try GistPreview(source: String(repeating: "❄", count: 30000))
  }
}
