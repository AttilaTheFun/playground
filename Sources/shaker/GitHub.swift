import ArgumentParser
import Foundation
import ShakerGitHub
import ShakerWorkspace

struct GitHub: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "github", abstract: "Sign in for a single GitHub operation.",
    subcommands: [Open.self, Save.self, Share.self])

  struct Login: ParsableArguments {
    @Option(name: .customLong("client-id"), help: "Public GitHub App client ID.") var clientID:
      String

    func connect() async throws -> GitHubAccount {
      let account = try await GitHubAccount.signIn(clientID: clientID) { prompt in
        let instructions =
          "Visit \(prompt.verificationURL.absoluteString) and enter \(prompt.code).\n"
        FileHandle.standardError.write(Data(instructions.utf8))
      }
      FileHandle.standardError.write(Data("Signed in as @\(account.login)\n".utf8))
      return account
    }
  }

  struct Location: ParsableArguments {
    @Argument(help: "GitHub owner/repository.") var repository: String
    @Argument(help: "Project file within that repository.") var path: String
    @Option(help: "Existing Git branch.") var branch: String

    func project() throws -> GitHubProject {
      try GitHubProject(repository: repository, branch: branch, path: path)
    }
  }

  struct Open: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Download one file to a new path and print the blob revision for the next save.")
    @OptionGroup var login: Login
    @OptionGroup var location: Location
    @Option(name: .shortAndLong, help: "New local file.") var output: String

    func run() async throws {
      let project = try location.project()
      let file = URL(fileURLWithPath: output)
      guard
        file.pathExtension.lowercased() == (project.path as NSString).pathExtension.lowercased(),
        !FileManager.default.fileExists(atPath: file.path)
      else {
        throw ValidationError("Choose an unused filename with the same extension.")
      }
      let account = try await login.connect()
      let revision = try await account.open(project)
      try revision.content.write(to: file, options: .withoutOverwriting)
      print(revision.blob)
    }
  }

  struct Save: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Commit one project file and print its new blob revision.")
    @OptionGroup var login: Login
    @OptionGroup var location: Location
    @Argument(help: "Swift or Shaker file to upload.") var input: String
    @Option(help: "Blob revision from the last open or save.") var base: String?
    @Flag(help: "Create a new file. Refuse an existing path.") var create = false

    func run() async throws {
      let project = try location.project()
      let file = try ProjectFile(opening: URL(fileURLWithPath: input))
      guard (base == nil) == create, file.isSwift == project.path.lowercased().hasSuffix(".swift")
      else {
        throw ValidationError("Use either --create or --base REVISION and matching file types.")
      }
      let content = file.original
      guard !content.isEmpty && content.count <= 1_000_000 else { throw GitHubError.invalidSource }
      if let base, base.range(of: #"\A[0-9a-f]{40}\z"#, options: .regularExpression) == nil {
        throw ValidationError("Use the full blob revision from the last open or save.")
      }
      let account = try await login.connect()
      let updated: GitHubRevision
      if let base {
        updated = try await account.save(project, replacing: base, content: content)
      } else {
        updated = try await account.create(project, content: content)
      }
      print(updated.blob)
    }
  }

  struct Share: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Review a Swift file and publish a new unlisted Gist after confirmation.")
    @OptionGroup var login: Login
    @Argument(help: "Swift source file.") var input: String
    @Option(help: "HTTPS URL of a trusted Shaker player to use for the link.") var player: String

    func run() async throws {
      guard let url = URL(string: player), url.scheme == "https", url.host != nil,
        url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
      else {
        throw ValidationError("Provide the HTTPS address of a trusted Shaker player.")
      }
      let file = try ProjectFile(opening: URL(fileURLWithPath: input))
      guard file.isSwift else { throw GitHubError.invalidSource }
      let copy = try GistPreview(source: String(decoding: file.original, as: UTF8.self))
      let account = try await login.connect()
      let published = try await account.publish(copy) { preview in
        // Quote controls so untrusted source can't issue terminal commands.
        let lines = preview.source.split(separator: "\n", omittingEmptySubsequences: false)
        let review = lines.map { String(reflecting: String($0)) }.joined(separator: "\n")
        FileHandle.standardError.write(
          Data(
            """
            Main.swift (\(preview.byteCount) bytes), no other files or assets
            \(review)
            Anyone with the link can read and copy this source. Check for private information.
            Type PUBLISH to create an unlisted Gist. Anything else cancels.
            \n
            """.utf8))
        return readLine() == "PUBLISH"
      }
      if let published { print(url.absoluteString + published.fragment) }
    }
  }
}
