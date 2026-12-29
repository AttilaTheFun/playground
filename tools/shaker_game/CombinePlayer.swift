// The splash already serves Isomer scripts under runtime/. Copy the
// existing tree first, then add only the two disjoint player subtrees.
import ArgumentParser
import Foundation

@main
struct CombinePlayer: ParsableCommand {
    @Option var output: String
    @Option var site: String
    @Option var player: String?
    @Option var manifest: String

    func run() throws {
        let files = FileManager.default
        let root = URL(fileURLWithPath: output)
        func copy(_ source: String, into directory: URL) throws {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            // Materialize Bazel input symlinks, including hidden files.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/cp")
            process.arguments = ["-RL", source + "/.", directory.path + "/"]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ValidationError("Site copy failed.") }
        }
        try copy(site, into: root)
        guard let player else { return }
        let runtime = root.appendingPathComponent("runtime")
        for directory in [root, runtime] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        }
        let folders = ["play", "runtime/ftls"]
        for name in folders {
            guard !files.fileExists(atPath: root.appendingPathComponent(name).path) else {
                throw ValidationError("The site already contains \(name).")
            }
        }
        for name in folders {
            try copy(player + "/" + name, into: root.appendingPathComponent(name))
        }
        try PlayerInventory.check(root, folders: folders, manifest: manifest)
    }
}
