import Foundation
import Glibc

typealias Object = [String: Any]

/// A private DevTools pipe to one ephemeral Chromium, with no listening port.
/// Fetch interception serves the Bazel tree. The page needs no HTTP server,
/// installed browser package, or access to any other origin.
final class Chrome {
    private let requests = Pipe()
    private let replies = Pipe()
    private var pid: pid_t = 0
    private var commands = Commands()
    private var buffered = Data()
    private var session: String?
    private var target: String?
    private let site: Site
    private let log: URL
    private(set) var loaded = Set<String>()
    private let missing: Set<String>

    static func executable() throws -> String {
        let env = ProcessInfo.processInfo.environment
        let bins = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        let paths = ["CHROME", "CDP_CHROME", "CHROMIUM"].compactMap { env[$0] }
            + ["/opt/chrome/chrome"]
            + bins.flatMap { bin in ["google-chrome", "chromium", "chrome"].map { bin + "/" + $0 } }
        guard let chrome = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw Failure("Set CHROME to a Chrome for Testing or Chromium executable")
        }
        return chrome
    }

    init(path: String, site: Site, work: URL, missing: Set<String> = [],
         showScrollbars: Bool = false, arguments: [String] = []) throws {
        self.site = site
        self.missing = missing
        log = work.appendingPathComponent("chrome.log")
        var actions = posix_spawn_file_actions_t()
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, requests.fileHandleForReading.fileDescriptor, 3)
        posix_spawn_file_actions_adddup2(&actions, replies.fileHandleForWriting.fileDescriptor, 4)
        posix_spawn_file_actions_addopen(&actions, 2, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        var args = [
            path, "--headless=new", "--remote-debugging-pipe", "--user-data-dir=\(work.path)/profile",
            "--no-first-run", "--no-default-browser-check", "--disable-dev-shm-usage",
            "--disable-background-networking", "--disable-component-update", "--disable-default-apps",
            "--disable-features=NetworkTimeServiceQuerying,DnsOverHttpsUpgrade,AimEnabled,PreconnectToSearch,AutofillServerCommunication",
            "--disable-sync", "--disable-domain-reliability", "--host-resolver-rules=MAP * ~NOTFOUND",
            "--mute-audio", "--enable-unsafe-webgpu", "--use-angle=swiftshader",
            "--enable-features=Vulkan", "--use-vulkan=swiftshader",
        ]
        if !showScrollbars { args.append("--hide-scrollbars") }
        args += arguments
        if getuid() == 0 && !args.contains("--no-sandbox") { args.append("--no-sandbox") }
        let argv = (args + ["about:blank"]).map { strdup($0) } + [nil]
        let environment = ["HOME=\(work.path)", "TMPDIR=\(work.path)", "PATH=/usr/bin:/bin", "LANG=C.UTF-8"]
        let env = environment.map { strdup($0) } + [nil]
        defer { (argv + env).forEach { free($0) } }
        let result = posix_spawn(&pid, path, &actions, nil, argv, env)
        guard result == 0 else { throw Failure("Could not start \(path) (errno \(result))") }
        requests.fileHandleForReading.closeFile()
        replies.fileHandleForWriting.closeFile()
        signal(SIGPIPE, SIG_IGN)
    }

    func close() {
        guard pid > 0 else { return }
        session = nil
        _ = try? post("Browser.close", [:])
        requests.fileHandleForWriting.closeFile()
        for _ in 0..<50 {
            if waitpid(pid, nil, WNOHANG) != 0 { return }
            usleep(50_000)
        }
        kill(pid, SIGKILL)
        waitpid(pid, nil, 0)
    }

    func open(downloads: URL, touch: Bool = true) throws {
        var options: Object = ["url": "about:blank"]
        var files: Object = ["behavior": "allow", "downloadPath": downloads.path]
        if let target {
            // The link recipient must start without the creator's local save.
            session = nil
            try send("Target.closeTarget", ["targetId": target])
            let fresh = try send("Target.createBrowserContext")
            guard let context = fresh["browserContextId"] as? String else { throw Failure("No fresh Chrome context") }
            options["browserContextId"] = context
            files["browserContextId"] = context
        }
        // The first command also waits for a cold CI browser to start.
        try send("Browser.setDownloadBehavior", files, timeout: 60)
        let created = try send("Target.createTarget", options)
        guard let id = created["targetId"] as? String else { throw Failure("No Chrome page") }
        target = id
        let attached = try send("Target.attachToTarget", ["targetId": id, "flatten": true])
        session = attached["sessionId"] as? String
        guard session != nil else { throw Failure("No Chrome session") }
        try send("Page.enable")
        try send("Runtime.enable")
        // The page also serves the compiler worker’s requests. A dedicated
        // worker target has no separate Fetch domain in Chrome for Testing.
        try send("Fetch.enable", ["patterns": [["urlPattern": "*"]]])
        if touch { try send("Emulation.setTouchEmulationEnabled", ["enabled": true, "maxTouchPoints": 5]) }
    }

    /// Asset replies can arrive after the command that requested the page
    /// has finished. Match the ID before attributing any protocol error.
    struct Commands {
        private var sequence = 0
        private var pending = [Int: String]()

        mutating func issue(_ method: String) -> Int {
            sequence += 1
            pending[sequence] = method
            return sequence
        }

        mutating func receive(_ reply: Object, awaiting current: Int) throws -> Object? {
            guard let id = reply["id"] as? Int, let method = pending.removeValue(forKey: id) else {
                throw Failure("Unknown DevTools reply ID \(String(describing: reply["id"]))")
            }
            if let error = reply["error"] { throw Failure("\(method) failed: \(error)") }
            guard let result = reply["result"] as? Object else { throw Failure("Missing \(method) result") }
            if id == current { return result }
            guard method == "Fetch.fulfillRequest" else { throw Failure("Unexpected \(method) reply") }
            return nil
        }
    }

    private func post(_ method: String, _ params: Object) throws -> Int {
        let sequence = commands.issue(method)
        var command: Object = ["id": sequence, "method": method, "params": params]
        command["sessionId"] = session
        var data = try JSONSerialization.data(withJSONObject: command, options: .withoutEscapingSlashes)
        data.append(0)
        try requests.fileHandleForWriting.write(contentsOf: data)
        return sequence
    }

    private func next(before deadline: Date) throws -> Object {
        while Date() < deadline {
            if let end = buffered.firstIndex(of: 0) {
                let data = buffered.prefix(upTo: end)
                buffered.removeSubrange(...end)
                guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { break }
                return object
            }
            var fd = pollfd(fd: replies.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&fd, 1, 500) > 0 else { continue }
            let data = replies.fileHandleForReading.availableData
            guard !data.isEmpty else {
                let reason = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                throw Failure("Chromium closed its DevTools pipe. \(reason.prefix(800))")
            }
            buffered.append(data)
        }
        throw Failure("Timeout waiting for a Chromium reply")
    }

    @discardableResult
    func send(_ method: String, _ params: Object = [:], timeout: TimeInterval = 30) throws -> Object {
        let id = try post(method, params)
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let value = try next(before: deadline)
            if value["id"] != nil || value["error"] != nil {
                if let result = try commands.receive(value, awaiting: id) { return result }
                continue
            }
            let event = value["params"] as? Object ?? [:]
            switch value["method"] as? String {
            case "Fetch.requestPaused":
                guard let request = event["request"] as? Object, let url = request["url"] as? String,
                      let key = event["requestId"] as? String, request["method"] as? String == "GET"
                else { throw Failure("Unexpected browser request") }
                // Chromium asks for this independently of the page.
                if url == "https://shaker.test/favicon.ico" {
                    _ = try post("Fetch.fulfillRequest", ["requestId": key, "responseCode": 204])
                    continue
                }
                if missing.contains(url) {
                    _ = try post("Fetch.fulfillRequest", ["requestId": key, "responseCode": 404])
                    continue
                }
                let asset = try site.asset(url)
                loaded.insert(asset.name)
                _ = try post("Fetch.fulfillRequest", [
                    "requestId": key, "responseCode": 200, "responseHeaders": asset.headers,
                    "body": asset.data.base64EncodedString(),
                ])
            case "Runtime.exceptionThrown", "Inspector.targetCrashed":
                throw Failure("Browser error: \(String(describing: event).prefix(700))")
            case "Runtime.consoleAPICalled" where event["type"] as? String == "error":
                throw Failure("Console error: \(String(describing: event["args"]).prefix(500))")
            default: break
            }
        }
    }

    func evaluate(_ expression: String) throws -> Any? {
        let reply = try send("Runtime.evaluate", ["expression": expression, "returnByValue": true, "awaitPromise": true])
        guard reply["exceptionDetails"] == nil, let result = reply["result"] as? Object else {
            throw Failure("Page evaluation failed: \(String(describing: reply).prefix(600))")
        }
        return result["value"]
    }
}
