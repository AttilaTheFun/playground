// Run once to prepare a local site. Only the fixed host goes through the
// SDK toolchain. Edits go from source to Wasm in the browser Worker.
import Foundation

@main
enum Stage {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static let revision = "87b01e804ed6beb7c6b4918ef9e36b419295f5ba"

    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [tool] + arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure("\(tool) exited with \(process.terminationStatus)") }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6 else {
            throw Failure("usage: stage WASI_ROOT PLAYGROUND_SDK FTLS_CHECKOUT SITE NEW_SITE")
        }
        let files = FileManager.default
        let wasi = URL(fileURLWithPath: args[1])
        let paths = CompilerArguments.Paths(
            wasiSDK: wasi.appendingPathComponent("WASI.sdk").path,
            swiftStatic: wasi.appendingPathComponent("swift.xctoolchain/usr/lib/swift_static").path)
        let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: args[2]))
        let checkout = URL(fileURLWithPath: args[3])
        let site = URL(fileURLWithPath: args[4]).resolvingSymlinksInPath()
        let destination = URL(fileURLWithPath: args[5])
        let source = URL(fileURLWithPath: "tools/playground/ftls")
        guard !files.fileExists(atPath: destination.path) else { throw Failure("Choose a new output directory") }
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        // Read only the pinned sources, independent of local edits or branch.
        let compiler = work.appendingPathComponent("compiler")
        let worker = work.appendingPathComponent("assets")
        let archive = work.appendingPathComponent("ftls.tar")
        try files.createDirectory(at: compiler, withIntermediateDirectories: false)
        try run("git", ["-C", checkout.path, "archive", "--format=tar", "-o", archive.path,
                        revision, "Sources/FTLS", "Sources/FTLSCore", "Tools/BrowserWorker"])
        try run("tar", ["-xf", archive.path, "-C", compiler.path])
        try run("swift", ["Tools/BrowserWorker/Check.swift", wasi.path, "--stage", worker.path], in: compiler)

        let object = work.appendingPathComponent("Host.o").path
        let reactor = work.appendingPathComponent("host.wasm")
        try run("swift-frontend", CompilerArguments.frontend(
            files: [source.appendingPathComponent("Host.swift").path],
            object: object, moduleCache: work.appendingPathComponent("cache").path,
            paths: paths, sdk: sdk))
        try run("wasm-ld", CompilerArguments.link(
            object: object, output: reactor.path, paths: paths, sdk: sdk))

        try files.copyItem(at: site, to: destination)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        let overlay = destination.appendingPathComponent("ftls")
        try files.createDirectory(at: overlay, withIntermediateDirectories: false)
        for name in ["compiler.js", "worker.js", "live-view.js", "ftls.wasm"] {
            try files.copyItem(at: worker.appendingPathComponent(name), to: overlay.appendingPathComponent(name))
        }
        try files.copyItem(at: source.appendingPathComponent("shaker.js"), to: overlay.appendingPathComponent("shaker.js"))
        try files.copyItem(at: reactor, to: overlay.appendingPathComponent("host.wasm"))
    }
}
