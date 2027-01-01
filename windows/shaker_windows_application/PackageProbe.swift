import Foundation
import ShakerWorkspace

/// Exercise the actual package paths under Wine without a graphics device
/// or an existing user profile. Never launch a tool or evaluate the input.
@main private enum PackageProbe {
    private enum Failure: Error {
        case usage, invalidDirectory, examples, template, relaunch, incompleteToolchain
    }

    static func main() {
        var stage = "package_probe [--require-compiler]"
        do {
            let flags = Array(CommandLine.arguments.dropFirst())
            guard flags.isEmpty || flags == ["--require-compiler"] else { throw Failure.usage }
            stage = "temporary directory"
            let manager = FileManager.default
            let app = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
            let profile = manager.temporaryDirectory.appendingPathComponent("Shaker Probe \(UUID().uuidString)")
            try manager.createDirectory(at: profile, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: profile) }

            stage = "directory identity"
            let info = try manager.attributesOfItem(atPath: profile.path)
            print("IDENTITY volume=\(info[.systemNumber] != nil) file=\(info[.systemFileNumber] != nil)")
            guard let directory = try PackageDirectory(opening: profile, matching: profile.path) else {
                throw Failure.invalidDirectory
            }
            try directory.check()
            let root = profile.appendingPathComponent("shaker", isDirectory: true)

            stage = "Examples.zip"
            let zip = try Data(contentsOf: app.appendingPathComponent("Examples.zip"))
            stage = "first launch"
            guard let examples = try ProjectBundle.installOnce(in: root, archive: { zip }),
                  let folder = try SwiftPackageFolder(opening: examples, includingResources: true) else {
                throw Failure.examples
            }
            print("PASS Examples")

            stage = "Examples product plans"
            try PackageChecks.plans(folder)
            stage = "Studio discovery and save"
            let saved = try PackageChecks.save(folder)
            print("PASS Studio save and plan invalidation")

            stage = "Toolkit creation"
            var store = LocalPackages(root: root)
            let kit = try store.create(named: "New Toolkit", from: .toolkit)
            guard let project = try SwiftPackageFolder(opening: kit, includingResources: true) else {
                throw Failure.template
            }
            stage = "product selection"
            try PackageChecks.toolkit(project)
            print("PASS Toolkit plans and resources")

            stage = "relaunch"
            var restored = LocalPackages(root: root)
            restored.refresh()
            guard restored.projects == [kit],
                  let url = try ProjectBundle.installOnce(in: root, archive: { throw Failure.relaunch }),
                  let previous = try SwiftPackageFolder(opening: url),
                  try previous.open(saved.path).original == saved.data else { throw Failure.relaunch }
            print("PASS saved project relaunch")
            stage = "compiler assets"
            var missing = false
            for mode in [WindowsToolchain.Product.command, .library, .application] {
                let issue = WindowsToolchain.problem(in: app, for: mode)
                if let issue {
                    print("UNAVAILABLE \(mode) \(issue)")
                    missing = true
                } else {
                    print("PASS \(mode) compiler files present")
                }
            }
            if missing && flags.contains("--require-compiler") { throw Failure.incompleteToolchain }
            print("PASS package probe")
        } catch {
            print("FAIL \(stage) \(error)")
            exit(1)
        }
    }
}
