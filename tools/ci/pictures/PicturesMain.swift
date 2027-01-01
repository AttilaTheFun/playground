import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum PicturesMain {
    static func base(_ document: Coverage.Document, env: [String: String]) async throws -> String {
        guard let token = env["GH_TOKEN"], !token.isEmpty, let repo = env["GITHUB_REPOSITORY"],
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=100") else {
            throw Pictures.Failure.arguments
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Coverage.Failure.base }
        let releases = try JSONDecoder().decode([Coverage.Release].self, from: data)
        return try Coverage.previous(releases, below: document.version)
    }

    static func overlap(_ args: [String], env: [String: String]) throws {
        guard let kind = env["PROOF_KIND"], let apps = env["APPS"], let parts = env["PARTS"],
              args.first == "juicebox-ci" else { throw Pictures.Failure.arguments }
        let browser = Pictures.child(["tools/ci/proof.sh", "--stage", "shoot", "--platform", "web",
                                      "--kind", kind, "--apps", apps, "--review", parts + "/proof-part-web"])
        browser.environment = env.filter { key, _ in
            !["GH_TOKEN", "GITHUB_TOKEN", "NIMBUS_GRANT", "NIMBUS_KEYS", "NIMBUS_SERVERS"].contains(key)
                && !key.hasPrefix("ACTIONS_")
        }
        try coordinate([("Chrome", browser), ("Apple packages", Pictures.child(args))])
    }

    private static func coordinate(_ jobs: [(String, Process)]) throws {
        let wake = DispatchSemaphore(value: 0)
        var signals: [any DispatchSourceSignal] = []
        defer { for source in signals { source.cancel() } }
        try Pictures.join(jobs, wake: wake) {
            signals = [SIGINT, SIGTERM].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
                source.setEventHandler { wake.signal() }
                source.activate()
                return source
            }
        }
    }

    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            let env = ProcessInfo.processInfo.environment
            switch args.first {
            case "overlap":
                try overlap(Array(args.dropFirst()), env: env)
            case "shoot-apple":
                guard args.count == 2 else { throw Pictures.Failure.arguments }
                let ready = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: ready) }
                try coordinate(Pictures.applePictures(kind: args[1], ready: ready))
            case "apple":
                try Pictures.stage(in: URL(fileURLWithPath: ".ci"))
                Pictures.report("Apple apps staged")
            case "memory":
                Pictures.report(args.dropFirst().joined(separator: " "))
            case "base", "check":
                guard args.count >= 2 else { throw Pictures.Failure.arguments }
                let proof = URL(fileURLWithPath: args[1])
                let document = try JSONDecoder().decode(Coverage.Document.self,
                    from: Data(contentsOf: proof.appendingPathComponent("proof.json")))
                if args[0] == "base" {
                    print(try await base(document, env: env))
                } else {
                    guard args.count == 3 else { throw Pictures.Failure.arguments }
                    let diff = try JSONDecoder().decode(Coverage.Comparison.self,
                        from: Data(contentsOf: proof.appendingPathComponent("proof-diff.json")))
                    try Coverage.verify(document, diff, tag: args[2])
                    Pictures.report("\(document.items.count) captures checked against \(args[2])")
                }
            default:
                throw Pictures.Failure.arguments
            }
        } catch {
            Pictures.report("failed \(error)")
            exit(1)
        }
    }
}
