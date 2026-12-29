import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public enum GitHubError: Error, Equatable, CustomStringConvertible, Sendable {
  case invalidLocation, invalidSource, invalidResponse, offline, expired, denied, unavailable
  case conflict
  case rejected(Int)

  public var description: String {
    switch self {
    case .invalidLocation: "Check the GitHub owner, repository, branch and project path."
    case .invalidSource:
      "Choose a nonempty UTF-8 Swift or Shaker file under 1 MB. Gists accept up to 64 KiB of Swift."
    case .invalidResponse:
      "Unexpected response from GitHub. Check the remote before retrying a write."
    case .offline: "Could not reach GitHub. Check the remote before retrying a write."
    case .expired: "GitHub authorization expired. Sign in again."
    case .denied: "GitHub access was denied. Check the app installation and permissions."
    case .unavailable: "GitHub could not find this project or grant access to it."
    case .conflict: "GitHub declined the revision. Reopen the remote copy and compare your edits."
    case .rejected(let status): "GitHub returned HTTP \(status)."
    }
  }
}

private final class Direct: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

struct Transport: Sendable {
  let send: @Sendable (URLRequest) async throws -> (Int, Data)
  let sleep: @Sendable (Int) async throws -> Void

  static func github() -> Self {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 40
    return Self(
      send: { request in
        let session = URLSession(configuration: config, delegate: Direct(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        return (http.statusCode, data)
      }, sleep: { try await Task.sleep(for: .seconds($0)) })
  }

  func request<T: Decodable>(
    _ url: URL, method: String = "GET", body: Data? = nil,
    bearer: String? = nil
  ) async throws -> T {
    try Task.checkCancellation()
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.httpBody = body
    request.setValue("Shaker", forHTTPHeaderField: "User-Agent")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let bearer {
      request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
    }
    let result: (Int, Data)
    do { result = try await send(request) } catch {
      try Task.checkCancellation()
      throw GitHubError.offline
    }
    switch result.0 {
    case 200, 201: break
    case 401: throw GitHubError.expired
    case 403: throw GitHubError.denied
    case 404: throw GitHubError.unavailable
    case 409 where method == "PUT", 422 where method == "PUT": throw GitHubError.conflict
    default: throw GitHubError.rejected(result.0)
    }
    guard result.1.count <= 2_000_000,
      let message = try? JSONDecoder().decode(T.self, from: result.1)
    else { throw GitHubError.invalidResponse }
    return message
  }
}

public struct DevicePrompt: Sendable {
  public let verificationURL: URL
  public let code: String
}

/// An individual sign-in. No process-wide credentials, refresh token store,
/// cookies, redirect handling or token handoff to a project or MCP client.
public actor GitHubAccount {
  public nonisolated let login: String
  private let transport: Transport
  private var token: String?

  private init(login: String, token: String, transport: Transport) {
    self.login = login
    self.token = token
    self.transport = transport
  }

  public func signOut() { token = nil }

  public static func signIn(clientID: String, show: @Sendable (DevicePrompt) async -> Void)
    async throws -> GitHubAccount
  {
    try await signIn(clientID: clientID, transport: .github(), show: show)
  }

  static func signIn(
    clientID: String, transport: Transport,
    show: @Sendable (DevicePrompt) async -> Void
  ) async throws -> GitHubAccount {
    struct Code: Decodable {
      let device_code, user_code, verification_uri: String
      let expires_in, interval: Int
    }
    struct Grant: Decodable {
      let error, access_token, token_type: String?
      let interval: Int?
    }
    struct User: Decodable { let login: String }
    guard clientID.range(of: #"\A[A-Za-z0-9._-]{1,128}\z"#, options: .regularExpression) != nil
    else { throw GitHubError.denied }
    let start = ContinuousClock.now
    let code: Code = try await transport.request(
      URL(string: "https://github.com/login/device/code")!,
      method: "POST", body: JSONEncoder().encode(["client_id": clientID]))
    let verification = URL(string: "https://github.com/login/device")!
    guard code.verification_uri == verification.absoluteString,
      code.user_code.range(of: #"\A[A-Z0-9]{4}-[A-Z0-9]{4}\z"#, options: .regularExpression) != nil,
      !code.device_code.isEmpty, (1...3600).contains(code.expires_in),
      (1...3600).contains(code.interval)
    else { throw GitHubError.invalidResponse }
    await show(DevicePrompt(verificationURL: verification, code: code.user_code))
    let body = try JSONEncoder().encode([
      "client_id": clientID, "device_code": code.device_code,
      "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
    ])
    var interval = code.interval
    let deadline = start.advanced(by: .seconds(code.expires_in))
    while ContinuousClock.now.advanced(by: .seconds(interval)) < deadline {
      try await transport.sleep(interval)
      guard ContinuousClock.now < deadline else { break }
      let grant: Grant = try await transport.request(
        URL(string: "https://github.com/login/oauth/access_token")!,
        method: "POST", body: body)
      switch grant.error {
      case "authorization_pending": continue
      case "slow_down":
        guard (0...3600).contains(grant.interval ?? 0) else { throw GitHubError.invalidResponse }
        interval = max(interval + 5, grant.interval ?? 0)
      case "expired_token": throw GitHubError.expired
      case nil:
        guard grant.token_type?.lowercased() == "bearer", let token = grant.access_token,
          !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw GitHubError.invalidResponse }
        let user: User = try await transport.request(
          URL(string: "https://api.github.com/user")!, bearer: token)
        guard user.login.range(of: #"\A[A-Za-z0-9_-]{1,100}\z"#, options: .regularExpression) != nil
        else { throw GitHubError.invalidResponse }
        try Task.checkCancellation()
        return GitHubAccount(login: user.login, token: token, transport: transport)
      default: throw GitHubError.denied
      }
    }
    throw GitHubError.expired
  }

  func api<T: Decodable & Sendable>(_ url: URL, method: String = "GET", body: Data? = nil)
    async throws -> T
  {
    guard let token else { throw GitHubError.expired }
    guard url.scheme == "https", url.host == "api.github.com", url.port == nil,
      url.user == nil, url.password == nil
    else { throw GitHubError.invalidLocation }
    return try await transport.request(url, method: method, body: body, bearer: token)
  }
}
