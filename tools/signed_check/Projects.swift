import Foundation
import ShakerWorkspace

/// Real projects in a fresh editor home. Both use the same random filename,
/// preference and account, so the guest's identity must distinguish them.
struct Projects {
    struct Project: Codable {
        let id: String
        let name: String
    }

    let first = Project(id: UUID().uuidString, name: "First")
    let second = Project(id: UUID().uuidString, name: "Second")
    let account = "signed-check-" + UUID().uuidString
    let support: URL
    let signed: Bool
    var route: [Project] { [first, second, first] }

    /// Inspect the manifests actually installed by the packaged editor. The
    /// editor also accepts legacy revision pins, but new releases must not.
    func verifyBundledVersions(_ version: String?) throws {
        guard let version else { return } // Unstamped preflight
        guard OrbitExample.shakerVersion == version else {
            throw Failure("Bundled Shaker version \(OrbitExample.shakerVersion) differs from release \(version)")
        }
        let root = support.resolvingSymlinksInPath().appendingPathComponent("shaker")
        for path in ["BundledOrbit/Orbit", "BundledProjects/Examples"] {
            let folder = root.appendingPathComponent(path)
            guard folder.resolvingSymlinksInPath().path == folder.path,
                  let package = try? SwiftPackageFolder(opening: folder), let summary = package.summary else {
                throw Failure("Missing or unreadable installed \(path)/Package.swift")
            }
            guard summary.dependencies.count == 1,
                  summary.dependencies[0].matches(url: OrbitExample.shakerURL, exact: version) else {
                throw Failure("\(path)/Package.swift must depend only on \(OrbitExample.shakerURL) at exact version \(version)")
            }
        }
        say("Installed Orbit and Examples both require Shaker \(version) exactly.")
    }

    func source(_ project: Project) -> URL {
        support.appendingPathComponent("shaker/\(project.id)/App.swift")
    }

    func expectSaved(_ text: String, for project: Project, seconds: TimeInterval = 5) throws {
        let file = source(project)
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            guard file.resolvingSymlinksInPath().path == support.resolvingSymlinksInPath()
                .appendingPathComponent("shaker/\(project.id)/App.swift").path else {
                throw Failure("Unexpected link in \(project.name)/App.swift")
            }
            if try Data(contentsOf: file) == Data(text.utf8) { return }
            if Date() >= deadline { throw Failure("MCP did not autosave \(project.name)/App.swift") }
            Thread.sleep(forTimeInterval: 0.05)
        } while true
    }

    func seed(_ template: String) throws {
        let folder = support.appendingPathComponent("shaker")
        let index = folder.appendingPathComponent("projects.json")
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw Failure("Expected a fresh fixture home") }
        for project in [first, second] {
            let root = folder.appendingPathComponent(project.id)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let source = template.replacingOccurrences(of: "__PROJECT__", with: project.name)
                .replacingOccurrences(of: "__ACCOUNT__", with: account)
                .replacingOccurrences(of: "__SIGNED__", with: String(signed))
            try Data(source.utf8).write(to: root.appendingPathComponent("App.swift"))
        }
        struct Index: Encodable {
            let projects: [Project]
            let selection: String
        }
        try JSONEncoder().encode(Index(projects: [first, second], selection: first.id)).write(to: index)
    }

    func report(_ project: Project) -> URL {
        support.appendingPathComponent("runs/\(project.id)/Library/Application Support/\(account).result")
    }

    func read(_ project: Project, child: Child) throws -> String {
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            guard child.process.isRunning else { throw Failure("Editor exited during \(project.name)") }
            for candidate in [first, second] {
                let url = report(candidate)
                guard let text = try? String(contentsOf: url, encoding: .utf8), text.hasSuffix(" end") else { continue }
                guard candidate.id == project.id else { throw Failure("Wrong home for \(project.name)") }
                try FileManager.default.removeItem(at: url)
                return text
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        let logs = try child.log()
        let stage = logs.contains("[shaker] guest:") ? "guest ran but no result in its home" :
            logs.contains("[shaker] project renderer:") ? "guest started but did not reply" : "no guest launch"
        throw Failure("Timeout checking \(project.name) (\(stage))")
    }

    /// No access is a capability gap. Once the first write works, a lost,
    /// missing or cross-project login is always a failure.
    func verify(_ reports: [String]) throws -> Int32? {
        guard reports.count == route.count else { throw Failure("Expected three guest reports") }
        var unavailable: Int32?
        for (i, project) in route.enumerated() {
            let fields = reports[i].split(separator: " ").map(String.init)
            let expected = i == 2 ? "First/First" : "empty/" + project.name
            guard fields.count == 5, fields[0] == project.name, fields[1] == expected, fields[2] == expected, fields[4] == "end" else {
                throw Failure("Wrong project, file or preference on run \(i + 1)")
            }
            let key = fields[3]
            if signed && i == 0 && key.hasPrefix("write:"), let code = Int32(key.dropFirst(6)),
               [-25291, -25294, -25308].contains(code) {
                // errSecNotAvailable, errSecNoSuchKeychain, errSecInteractionNotAllowed.
                unavailable = code
            }
            let login: String
            if let code = unavailable { login = i == 2 ? "empty/empty" : "write:\(code)" }
            else { login = signed ? expected : "off" }
            guard key == login else { throw Failure("Unexpected Keychain result on run \(i + 1)") }
        }
        return unavailable
    }
}
