// Exercise a real editor, its opt-in desktop MCP, and the FTLS child.
// Shared stdio client for the Linux and Mac checks. Each gets a fresh home.
import Foundation
#if os(macOS)
import Darwin
#else
import Glibc
#endif

typealias Object = [String: Any]
struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

/// The catalog is the output of //Examples/Orbit:mac_project. Only materialize
/// game sources and package notices in the driver's new, private directory.
struct OrbitFixture {
    static let gravity = "Orbit/Abilities/Gravity.swift"
    static let settings = "Orbit/Abilities/OpeningSettings.swift"
    let files: [String: String]
    let original: String

    init(catalog: URL) throws {
        let file = catalog.resolvingSymlinksInPath()
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size < 2_000_000 else {
            throw Failure("Expected a small, regular OrbitProject.json")
        }
        let data = try Data(contentsOf: file)
        let entries = try JSONDecoder().decode([String: String].self, from: data)
        let package = ["Package.swift", "LICENSE", "OrbitCredits.txt"]
        let required = package + [Self.gravity, Self.settings, "Orbit/OrbitApp.swift", "Orbit/OrbitCommandLine.swift"]
        guard entries.count <= 1024, Set(entries.keys.map { $0.lowercased() }).count == entries.count,
              required.allSatisfy({ entries[$0]?.isEmpty == false }),
              let source = entries[Self.gravity], source.utf8.count <= 65_536 else {
            throw Failure("Incomplete OrbitProject.json")
        }
        for name in entries.keys where !package.contains(name) {
            guard name.hasPrefix("Orbit/"), name.hasSuffix(".swift"), name.utf8.count <= 240,
                  name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({
                      !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("\\") && !$0.contains(":") && !$0.utf8.contains(0)
                  }) else { throw Failure("Unexpected path in OrbitProject.json") }
        }
        files = entries
        original = source
    }

    func stage(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        for (path, text) in files {
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        }
    }

    func verify(in directory: URL, gravity: String? = nil) throws {
        let root = directory.resolvingSymlinksInPath()
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("Shaker").path) else {
            throw Failure("The package unexpectedly includes framework sources")
        }
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            let expected = path == Self.gravity ? gravity ?? text : text
            guard file.resolvingSymlinksInPath().path == file.path,
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                  try Data(contentsOf: file) == Data(expected.utf8) else {
                throw Failure("Unexpected bytes or file location in the installed Orbit package")
            }
        }
    }
}

func line(_ handle: FileHandle) throws -> Data {
    var result = Data()
    while result.count < 65_536 {
        var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&fd, 1, 8000) > 0 else { throw Failure("No response from test process") }
        let bytes = handle.availableData
        guard !bytes.isEmpty else { throw Failure("Test process closed the pipe") }
        result.append(bytes)
        if result.last == 10 { return result }
    }
    throw Failure("Oversized reply")
}

func launch(_ binary: URL, _ arguments: [String], home: URL, env: [String: String] = [:],
            input: Pipe? = nil, output: Pipe? = nil, errors: Pipe? = nil) throws -> Process {
    let process = Process()
    process.executableURL = binary
    process.arguments = arguments
    process.currentDirectoryURL = home
    var environment = env.merging(["HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"]) { _, b in b }
    #if os(macOS)
    for key in ["USER", "LOGNAME", "__CF_USER_TEXT_ENCODING", "SECURITYSESSIONID"] {
        environment[key] = ProcessInfo.processInfo.environment[key]
    }
    environment["CFFIXED_USER_HOME"] = home.path
    environment["TMPDIR"] = home.appendingPathComponent("tmp").path + "/"
    environment["ISO_DRIVER"] = "none"
    #endif
    process.environment = environment
    process.standardInput = input ?? FileHandle.nullDevice
    if let output { process.standardOutput = output }
    if let errors { process.standardError = errors }
    try process.run()
    return process
}

func stop(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
    #if os(macOS)
    for _ in 0..<40 where process.isRunning { usleep(50_000) }
    if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
    #endif
    process.waitUntilExit()
}

#if os(Linux)
/// The runtime libraries already used by linux_editor.py. Xvfb chooses
/// the display number, never the caller's DISPLAY.
private struct Display {
    private let connection: OpaquePointer
    private let library: UnsafeMutableRawPointer

    init(_ address: String) throws {
        guard let library = dlopen("libXtst.so.6", RTLD_NOW) else { throw Failure("libXtst unavailable") }
        self.library = library
        let open = unsafeBitCast(dlsym(library, "XOpenDisplay"),
            to: (@convention(c) (UnsafePointer<CChar>) -> OpaquePointer?).self)
        guard let connection = open(address) else { throw Failure("Could not open Xvfb") }
        self.connection = connection
    }

    private func function<T>(_ name: String) -> T {
        unsafeBitCast(dlsym(library, name), to: T.self)
    }

    func close() {
        let close: @convention(c) (OpaquePointer) -> Int32 = function("XCloseDisplay")
        _ = close(connection)
        dlclose(library)
    }

    func click(_ x: Int32, _ y: Int32) throws {
        let move: @convention(c) (OpaquePointer, Int32, Int32, Int32, UInt) -> Int32 = function("XTestFakeMotionEvent")
        let press: @convention(c) (OpaquePointer, UInt32, Int32, UInt) -> Int32 = function("XTestFakeButtonEvent")
        guard move(connection, 0, x, y, 0) != 0, press(connection, 1, 1, 40) != 0,
              press(connection, 1, 0, 40) != 0 else { throw Failure("Could not click on Xvfb") }
        flush()
    }

    func type(_ path: String) throws {
        let code: @convention(c) (OpaquePointer, UInt) -> UInt8 = function("XKeysymToKeycode")
        let key: @convention(c) (OpaquePointer, UInt32, Int32, UInt) -> Int32 = function("XTestFakeKeyEvent")
        for byte in path.utf8 {
            let symbol = UInt32(code(connection, UInt(byte)))
            guard symbol != 0, key(connection, symbol, 1, 14) != 0,
                  key(connection, symbol, 0, 14) != 0 else { throw Failure("Could not enter test path") }
        }
        flush()
    }

    private func flush() {
        let sync: @convention(c) (OpaquePointer, Int32) -> Int32 = function("XSync")
        _ = sync(connection, 0)
        usleep(350_000)
    }
}
#endif

final class Desktop {
    private let input = Pipe(), output = Pipe()
    private let process: Process
    private var next = 0
    private(set) var compileMS = 0.0
    private(set) var prepareMS = 0.0

    init(_ binary: URL, home: URL) throws {
        process = try launch(binary, ["--mcp"], home: home, input: input, output: output)
    }

    func close() {
        guard process.isRunning else { return }
        try? input.fileHandleForWriting.close()
        stop(process)
    }

    private func send(_ body: Object) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: body) + [10])
    }

    private func request(_ name: String, _ params: Object) throws -> Object {
        next += 1
        try send(["id": next, "jsonrpc": "2.0", "method": name, "params": params])
        let reply = try JSONSerialization.jsonObject(with: line(output.fileHandleForReading)) as? Object
        guard reply?["id"] as? Int == next, let result = reply?["result"] as? Object else {
            throw Failure("Unexpected response to \(name)")
        }
        return result
    }

    func connect(preview: Bool = true) throws {
        _ = try request("initialize", ["protocolVersion": "2025-11-25", "capabilities": Object(),
                                      "clientInfo": ["name": "Orbit test", "version": "1"]])
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        let list = try request("tools/list", [:])["tools"] as? [Object]
        let expected = ["inspect", "replace_source"] + (preview ? ["run", "tap"] : [])
        guard let list, list.count == expected.count,
              Set(list.compactMap { $0["name"] as? String }) == Set(expected) else {
            throw Failure("Unexpected desktop tool set for preview = \(preview)")
        }
    }

    func call(_ name: String, _ args: Object = [:], denied: Bool = false) throws -> Object {
        let result = try request("tools/call", ["name": name, "arguments": args])
        guard (result["isError"] as? Bool ?? false) == denied,
              let content = result["content"] as? [Object], let text = content.first?["text"] as? String else {
            throw Failure("Unexpected access result for \(name) at request \(next)")
        }
        if denied { return [:] }
        guard let body = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object else {
            throw Failure("Invalid result for \(name)")
        }
        return body
    }

    func inspect(_ source: String, samples: [Float], rejected: String? = nil) throws -> String {
        let deadline = Date().addingTimeInterval(6)
        repeat {
            let file = try call("inspect")
            if file["file"] as? String == "Gravity.swift", file["source"] as? String == source,
               let revision = file["revision"] as? String,
               let result = file["liveFunction"] as? Object, result["name"] as? String == "gravityV1",
               result["samples"] as? [Float] == samples,
               result["installedRevision"] as? String == (rejected ?? revision),
               (result["diagnostic"] != nil) == (rejected != nil) {
                guard let compile = result["compileMS"] as? Double, let prepare = result["prepareMS"] as? Double,
                      compile >= 0, prepare >= compile else { throw Failure("Missing live compiler timings") }
                compileMS = compile
                prepareMS = prepare
                return revision
            }
            usleep(25_000)
        } while Date() < deadline
        throw Failure("The live preview did not report \(samples), failed edit expected \(rejected != nil)")
    }
}

#if os(Linux) && !MAC_LIVE_CHECK
@main struct LiveProductCheck {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Live product check failed. \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        guard CommandLine.arguments.count == 4, CommandLine.arguments[2] == "--catalog" else {
            throw Failure("Usage: live-product-check <desktop-binary> --catalog OrbitProject.json")
        }
        let binary = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let fixture = try OrbitFixture(catalog: URL(fileURLWithPath: CommandLine.arguments[3]))
        let files = FileManager.default
        let runfiles = binary.path + ".runfiles"
        guard files.fileExists(atPath: runfiles + "/_main")
                || files.fileExists(atPath: binary.deletingLastPathComponent().appendingPathComponent("shaker_toolchain").path)
        else { throw Failure("Stage the Linux app with its .runfiles or adjacent shaker_toolchain to enable Projects") }
        let home = URL(fileURLWithPath: "/tmp/live-" + UUID().uuidString.lowercased())
        try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: home) }
        let package = home.appendingPathComponent("game")
        try fixture.stage(in: package)
        let file = package.appendingPathComponent(OrbitFixture.gravity)
        let original = fixture.original
        func saved(_ expected: String) throws {
            for _ in 0..<100 {
                if try Data(contentsOf: file) == Data(expected.utf8) { return }
                usleep(30_000)
            }
            throw Failure("Gravity.swift did not autosave the expected source")
        }
        let display = Pipe()
        let server = try launch(URL(fileURLWithPath: "/usr/bin/Xvfb"),
                                ["-displayfd", "1", "-screen", "0", "1180x900x24", "-nolisten", "tcp"],
                                home: home, output: display)
        defer { stop(server) }
        let address = String(decoding: try line(display.fileHandleForReading), as: UTF8.self)
        guard let number = Int(address.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw Failure("No display") }
        let ui = try Display(":\(number)")
        defer { ui.close() }
        let app = try launch(binary, [], home: home, env: [
            "DISPLAY": ":\(number)", "LIBGL_ALWAYS_SOFTWARE": "1", "ISO_DRIVER": "none",
            "XDG_DATA_HOME": home.path + "/.local/share", "ISO_SHAKER_OPEN_PROJECT": "Counter",
            "RUNFILES_DIR": runfiles,
        ])
        defer { stop(app) }
        let ready = home.appendingPathComponent(".local/share/shaker/projects.json")
        for _ in 0..<150 where !files.fileExists(atPath: ready.path) { usleep(100_000) }
        guard app.isRunning, files.fileExists(atPath: ready.path) else { throw Failure("Desktop did not start") }
        sleep(1)
        try ui.click(70, 112)   // Settings
        try ui.click(121, 210)  // MCP Setup
        try ui.click(370, 406)  // Allow Editing & Preview
        try ui.click(165, 112)  // Done
        let client = try Desktop(binary, home: home)
        defer { client.close() }
        try client.connect()
        _ = try client.call("inspect", denied: true)
        try ui.click(317, 112)
        try ui.click(385, 249)
        try ui.type(package.path)
        try ui.click(337, 282)
        usleep(600_000)
        try ui.click(373, 372)  // Gravity.swift
        guard try client.call("inspect")["liveFunction"] == nil else {
            throw Failure("Opening a package must not start a preview")
        }
        try ui.click(371, 271)  // Start Live Preview
        let first = try client.inspect(original, samples: [0, 0])
        _ = try client.call("run", ["revision": first], denied: true)
        var revision = first, changed = original, previous = original
        var compile: [Double] = [], prepare: [Double] = [], total: [Double] = []
        for impulse in [4, 6, 8, 10, 11, 9, 7, 5, 3, 2, 6, 8] {
            let next = "return energy * airborne * \(impulse).0"
            previous = changed
            changed = original.replacingOccurrences(of: #"\breturn\s+0(?:\.0+)?\b"#, with: next,
                                                     options: .regularExpression)
            guard changed != original else { throw Failure("Expected the stock zero-impulse function") }
            let start = ProcessInfo.processInfo.systemUptime
            _ = try client.call("replace_source", ["revision": revision, "source": changed])
            revision = try client.inspect(changed, samples: [0, Float(impulse)])
            let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
            try saved(changed)
            compile.append(client.compileMS)
            prepare.append(client.prepareMS)
            total.append(ms)
            print(String(format: "Air %d  FTLS %.3f ms  ready %.3f ms  observed %.1f ms",
                         impulse, client.compileMS, client.prepareMS, ms))
        }
        for (label, values) in [("FTLS", compile), ("Preparation", prepare), ("Agent to MCP confirmation", total)] {
            let ordered = values.sorted()
            let middle = (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
            let p95 = ordered[Int(ceil(0.95 * Double(ordered.count))) - 1]
            print(label, String(format: "median %.3f ms  p95 %.3f ms", middle, p95))
        }
        _ = try client.call("replace_source", ["revision": first, "source": "stale"], denied: true)
        let invalid = "public func gravityV1("
        _ = try client.call("replace_source", ["revision": revision, "source": invalid])
        _ = try client.inspect(invalid, samples: [0, 8], rejected: revision)
        try saved(invalid)
        try ui.click(335, 218)  // Undo
        let beforeSwitch = try client.inspect(changed, samples: [0, 8])
        try saved(changed)
        try ui.click(333, 192)  // Files
        _ = try client.call("inspect", denied: true)
        try ui.click(367, 417)  // OpeningSettings.swift
        let sibling = try client.call("inspect")
        guard sibling["file"] as? String == "OpeningSettings.swift",
              sibling["source"] as? String == fixture.files[OrbitFixture.settings], sibling["liveFunction"] == nil else {
            throw Failure("Live results crossed file boundaries")
        }
        try ui.click(333, 192)
        try ui.click(367, 372)
        let afterSwitch = try client.inspect(changed, samples: [0, 8])
        guard afterSwitch != beforeSwitch else { throw Failure("Unexpected attachment reuse") }
        _ = try client.call("replace_source", ["revision": beforeSwitch, "source": "stale"], denied: true)
        try ui.click(335, 218)
        _ = try client.inspect(previous, samples: [0, 6])
        try saved(previous)
        try fixture.verify(in: package, gravity: previous)
        print("Broken Swift kept 8. Undo, switching files, stale refusal and Undo to 6 passed. Autosaves verified.")
    }
}
#endif
