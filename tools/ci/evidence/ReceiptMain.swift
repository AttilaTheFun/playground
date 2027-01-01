import Foundation

@main
enum ReceiptMain {
    static func output(_ command: String...) throws -> Data {
        let task = Process()
        let pipe = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = command
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw Mismatch.request }
        return data
    }

    static func checkout(_ expected: String) throws -> CheckedTree {
        _ = try output("git", "diff-index", "--quiet", "HEAD", "--")
        let names = try output("git", "rev-parse", "HEAD", "HEAD^{tree}", "HEAD:" + CheckedTree.path)
        let ids = String(decoding: names, as: UTF8.self).split(separator: "\n").map(String.init)
        let image = try output("sha256sum", "/etc/ci-image")
        guard ids.count == 3, ids[0] == expected,
              let checksum = String(decoding: image, as: UTF8.self).split(separator: " ").first else {
            throw Mismatch.identity
        }
        return try CheckedTree(commit: ids[0], tree: ids[1], workflow: ids[2], image: String(checksum))
    }

    static func resolve(_ env: [String: String], mode: String) throws -> String {
        guard let run = Int(env["GITHUB_RUN_ID"] ?? ""), run > 0,
              let attempt = Int(env["GITHUB_RUN_ATTEMPT"] ?? ""), attempt > 0,
              let repository = Int(env["GITHUB_REPOSITORY_ID"] ?? ""), repository > 0,
              let project = env["GITHUB_REPOSITORY"], let expected = env["GITHUB_SHA"] else {
            throw Mismatch.identity
        }
        let local = try checkout(expected)
        switch (mode, env["GITHUB_EVENT_NAME"]) {
        case ("record", "pull_request"):
            return try local.name(run: run, attempt: attempt)
        case ("check", "workflow_dispatch") where env["GITHUB_REF"] == "refs/heads/main":
            let request = PullRequest(local: local, repository: repository, run: run, attempt: attempt) { path in
                try output("gh", "api", "repos/" + project + "/" + path)
            }
            return String(try request.evidence())
        default:
            throw Mismatch.workflow
        }
    }

    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Mismatch.request }
            print(try resolve(ProcessInfo.processInfo.environment, mode: CommandLine.arguments[1]))
        } catch {
            let reason = (error as? Mismatch)?.rawValue ?? "unavailable data"
            let diagnostic = "No matching PR evidence (\(reason)). Run the release checks.\n"
            FileHandle.standardError.write(Data(diagnostic.utf8))
            exit(1)
        }
    }
}
