#if os(macOS) || os(Linux)
import Foundation
#if os(macOS)
import Darwin
#else
import Glibc
#endif

/// One explicit approval authorizes one build of the reviewed bytes. No
/// credential, project location or inherited environment travels with it.
/// Native code still runs with the host's permissions and must be trusted.
public final class NativeProductExecution: @unchecked Sendable {
    public enum Event: Sendable {
        case building, running, output(Data)
    }

    private let plan: NativeProductPlan
    private let lock = NSLock()
    private var started = false
    private var stopped = false
    private var process: NativeProductProcess?
    private var interactive = false

    public init(approved plan: NativeProductPlan) { self.plan = plan }

    #if os(macOS)
    /// Only the approved running GUI child may be brought forward.
    public var applicationProcessIdentifier: Int32? {
        lock.withLock {
            guard plan.launchesSwiftUIApp, interactive, !stopped else { return nil }
            return process?.pid
        }
    }

    // An unbundled SwiftUI executable can draw a window but macOS won't
    // activate it or deliver keystrokes. Give it its own temporary identity.
    // Keep the original build (including Bundle.module resources) intact.
    private func stageApplication(_ executable: URL, in root: URL) throws -> URL {
        let manager = FileManager.default
        let name = executable.lastPathComponent
        let bundle = root.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        for folder in [bundle, contents, macOS] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let metadata = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleExecutable": name,
            "CFBundleIdentifier": "app.shaker.run." + UUID().uuidString,
            "CFBundlePackageType": "APPL",
            "CFBundleName": name,
            "CFBundleVersion": "1",
        ], format: .xml, options: 0)
        try metadata.write(to: contents.appendingPathComponent("Info.plist"), options: .withoutOverwriting)
        let child = macOS.appendingPathComponent(name)
        try manager.copyItem(at: executable, to: child)

        // SwiftPM places Bundle.module bundles beside the product. The
        // macOS accessor looks in the main bundle's Resources directory.
        // Keep @loader_path siblings usable without duplicating large assets.
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try manager.createDirectory(at: resources, withIntermediateDirectories: false)
        let products = executable.deletingLastPathComponent()
        for item in try manager.contentsOfDirectory(at: products, includingPropertiesForKeys: nil) {
            let parent: URL
            switch item.pathExtension {
            case "bundle": parent = resources
            case "dylib": parent = macOS
            default: continue
            }
            let link = parent.appendingPathComponent(item.lastPathComponent)
            try manager.createSymbolicLink(at: link, withDestinationURL: item)
        }
        return child
    }
    #endif

    public func stop() {
        lock.withLock {
            stopped = true
            process?.stop()
        }
    }

    /// A canonical terminal echoes input, accepts a complete line or Ctrl-D
    /// and flushes a program's line-buffered output just like Terminal.
    public func send(_ text: String) throws {
        try lock.withLock {
            guard !stopped, interactive, let process else { throw NativeProductPlan.Issue.cancelled }
            try process.send(text)
        }
    }

    @concurrent public func run(report: @escaping @Sendable (Event) async -> Void) async throws -> Int32 {
        try lock.withLock {
            guard !started, !stopped else { throw NativeProductPlan.Issue.cancelled }
            started = true
        }
        return try await withTaskCancellationHandler {
            try await execute(report: report)
        } onCancel: {
            self.stop()
        }
    }

    private func execute(report: @escaping @Sendable (Event) async -> Void) async throws -> Int32 {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Shaker-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let directory = try PackageDirectory(opening: root) else { throw ProjectError.unsafeFile }
        defer {
            if (try? directory.check()) != nil { try? fm.removeItem(at: directory.url) }
        }
        let home = directory.url.appendingPathComponent("home", isDirectory: true)
        let temp = directory.url.appendingPathComponent("tmp", isDirectory: true)
        let build = directory.url.appendingPathComponent("build", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        let package = try ProjectBundle.create(at: directory.url.appendingPathComponent("source", isDirectory: true),
                                               files: plan.files)
        let environment = [
            "HOME": home.path, "CFFIXED_USER_HOME": home.path, "TMPDIR": temp.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            // SwiftPM clones its own local bare repositories into the build.
            // Retain Git’s direct-user restriction for local checkouts. Only
            // HTTPS is enabled for fetching remote dependencies.
            "GIT_CONFIG_COUNT": "3",
            "GIT_CONFIG_KEY_0": "protocol.allow", "GIT_CONFIG_VALUE_0": "never",
            "GIT_CONFIG_KEY_1": "protocol.https.allow", "GIT_CONFIG_VALUE_1": "always",
            "GIT_CONFIG_KEY_2": "protocol.file.allow", "GIT_CONFIG_VALUE_2": "user",
            "GIT_TERMINAL_PROMPT": "0", "GIT_CEILING_DIRECTORIES": directory.url.path,
        ]
        let arguments = [
            "build", "--product", plan.product, "-j", "2", "--scratch-path", build.path,
            "--cache-path", home.appendingPathComponent("cache").path,
            "--config-path", home.appendingPathComponent("config").path,
            "--security-path", home.appendingPathComponent("security").path, "--disable-netrc",
        ]
        let result = try await launch("/usr/bin/swift", arguments, directory: package, environment: environment,
                                      interactive: false, report: report)
        guard result == 0 else { throw NativeProductPlan.Issue.failed(result) }
        if plan.buildOnly { return result }
        try directory.check()
        let executable = build.appendingPathComponent("debug").appendingPathComponent(plan.product)
            .resolvingSymlinksInPath()
        let prefix = build.resolvingSymlinksInPath().path + "/"
        guard prefix.hasPrefix(directory.url.path + "/"), executable.path.hasPrefix(prefix),
              fm.isExecutableFile(atPath: executable.path) else { throw ProjectError.unsafeFile }
        var child = executable
        #if os(macOS)
        if plan.launchesSwiftUIApp { child = try stageApplication(executable, in: directory.url) }
        #endif
        return try await launch(child.path, [], directory: package, environment: environment,
                                interactive: true, report: report)
    }

    private func launch(_ path: String, _ arguments: [String], directory: URL, environment: [String: String],
                        interactive: Bool, report: @escaping @Sendable (Event) async -> Void) async throws -> Int32 {
        let child = try lock.withLock {
            guard !stopped else { throw NativeProductPlan.Issue.cancelled }
            let child = try NativeProductProcess(path, arguments, directory: directory, environment: environment)
            self.process = child
            self.interactive = interactive
            return child
        }
        defer {
            lock.withLock {
                child.stop()
                process = nil
            }
        }
        await report(interactive ? .running : .building)
        while true {
            // Keep draining after a fast exit so the last diagnostic survives.
            let (output, status) = try lock.withLock { try child.readAndCheck() }
            if !output.isEmpty { await report(.output(output)) }
            if let status {
                guard !lock.withLock({ stopped }) else { throw NativeProductPlan.Issue.cancelled }
                return status
            }
            if output.isEmpty { try await Task.sleep(for: .milliseconds(24)) }
        }
    }
}

/// The owning execution serializes all reads, writes, signals and reaping.
/// Each child gets a separate process group and a terminal for all three
/// standard descriptors. Neither a shell nor an inherited file is involved.
private final class NativeProductProcess: @unchecked Sendable {
    private let master: Int32
    let pid: pid_t
    private var exitCode: Int32?

    init(_ path: String, _ arguments: [String], directory: URL, environment: [String: String]) throws {
        func check(_ result: Int32) throws {
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
        }

        var reader: Int32 = -1, writer: Int32 = -1
        guard openpty(&reader, &writer, nil, nil, nil) == 0 else { throw POSIXError(.EIO) }
        var child: pid_t = 0
        defer {
            close(writer)
            if child == 0 { close(reader) }
        }
        guard fcntl(reader, F_SETFL, O_NONBLOCK) == 0 else { throw POSIXError(.EIO) }
        #if os(macOS)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
        #endif
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        #if os(macOS)
        if #available(macOS 26, *) {
            try check(posix_spawn_file_actions_addchdir(&actions, directory.path))
        } else {
            try check(posix_spawn_file_actions_addchdir_np(&actions, directory.path))
        }
        #else
        try check(posix_spawn_file_actions_addchdir_np(&actions, directory.path))
        #endif
        for fd: Int32 in 0...2 { try check(posix_spawn_file_actions_adddup2(&actions, writer, fd)) }
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        var mask = sigset_t()
        sigemptyset(&mask)
        try check(posix_spawnattr_setsigmask(&attributes, &mask))
        for signal in [SIGPIPE, SIGTERM, SIGINT, SIGHUP] { sigaddset(&mask, signal) }
        try check(posix_spawnattr_setsigdefault(&attributes, &mask))
        var flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        #if os(macOS)
        flags |= Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)
        #else
        try check(posix_spawn_file_actions_addclosefrom_np(&actions, 3))
        #endif
        try check(posix_spawnattr_setflags(&attributes, flags))
        let argv = ([path] + arguments).map { strdup($0) }
        let env = environment.map { strdup($0.key + "=" + $0.value) }
        defer { (argv + env).forEach { free($0) } }
        guard !argv.contains(nil), !env.contains(nil) else { throw POSIXError(.ENOMEM) }
        try check(posix_spawn(&child, path, &actions, &attributes, argv + [nil], env + [nil]))
        self.master = reader
        self.pid = child
    }

    func send(_ text: String) throws {
        let bytes = Array(text.utf8)
        guard exitCode == nil, bytes.count <= 4096,
              write(master, bytes, bytes.count) == bytes.count else { throw POSIXError(.EIO) }
    }

    func readAndCheck() throws -> (Data, Int32?) {
        var bytes = [UInt8](repeating: 0, count: 16_384)
        let count = read(master, &bytes, bytes.count)
        if count < 0 && errno != EAGAIN && errno != EIO && errno != EINTR { throw POSIXError(.EIO) }
        if exitCode == nil {
            // Leave the leader unreaped until its entire group has been
            // signalled. This prevents signalling a recycled process ID.
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT | WNOHANG) == 0 {
                if info.si_signo == SIGCHLD { stop() }
            } else if errno == ECHILD {
                exitCode = -1
            }
        }
        if count > 0 { return (Data(bytes.prefix(count)), nil) }
        return (Data(), exitCode)
    }

    func stop() {
        guard exitCode == nil else { return }
        _ = kill(-pid, SIGKILL)
        var status: Int32 = 0
        var waited: pid_t
        repeat { waited = waitpid(pid, &status, 0) } while waited == -1 && errno == EINTR
        let signal = status & 0x7f
        exitCode = waited == pid ? (signal == 0 ? status >> 8 : 128 + signal) : -1
    }

    deinit {
        stop()
        close(master)
    }
}
#endif
