import Foundation
import Glibc
import Testing

/// Exercise only the test binary's public stdio interface. The session
/// marker is observed for existence, never opened by the test.
final class DesktopMCPClient {
    private typealias Object = [String: Any]

    struct Snapshot: Decodable {
        let source: String
        let file: String
        let revision: String
    }

    private let helper = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var sequence = 0

    private static func configure(_ child: Process, for ui: LinuxDesktop) {
        child.executableURL = ui.executable
        child.arguments = ["--mcp"]
        child.currentDirectoryURL = ui.home
        child.environment = ["HOME": ui.home.path, "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"]
    }

    static func expectDisabled(_ ui: LinuxDesktop) throws {
        let child = Process(), stdout = Pipe(), stderr = Pipe()
        configure(child, for: ui)
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = stdout
        child.standardError = stderr
        try child.startChild()
        defer { child.stopChild() }
        try ui.wait("disabled helper exit", seconds: 5) { !child.isRunning }
        let response = try stdout.fileHandleForReading.readToEnd() ?? Data()
        let message = try stderr.fileHandleForReading.readToEnd() ?? Data()
        try #require(response.isEmpty)
        try #require(String(decoding: message, as: UTF8.self).contains("Open Shaker"))
    }

    init(_ ui: LinuxDesktop) throws {
        Self.configure(helper, for: ui)
        helper.standardInput = input
        helper.standardOutput = output
        try helper.startChild()
    }

    func close() {
        try? input.fileHandleForWriting.close()
        helper.stopChild()
    }

    func initialize() throws {
        let result = try rpc("initialize", [
            "protocolVersion": "2025-11-25", "clientInfo": ["name": "scripted-test", "version": "1"],
            "capabilities": Object(),
        ])
        let info = try #require(result["serverInfo"] as? Object)
        try #require(info["name"] as? String == "shaker")
        try write(["jsonrpc": "2.0", "method": "notifications/initialized"])
        try checkTools()
    }

    func checkTools() throws {
        let reply = try rpc("tools/list", [:])
        let tools = try #require(reply["tools"] as? [Object])
        let names = try tools.map { try #require($0["name"] as? String) }
        try #require(names == ["inspect", "replace_source"])
        for (name, tool) in zip(names, tools) {
            let annotations = try #require(tool["annotations"] as? Object)
            try #require(annotations["readOnlyHint"] as? Bool == (name == "inspect"))
        }
    }

    func expectIdle() throws {
        let response = try rpc("tools/call", ["name": "inspect"])
        try #require(response["isError"] as? Bool == true)
        let text = try content(response)
        try #require(text.contains("No active document"))
    }

    func inspect() throws -> Snapshot {
        let response = try rpc("tools/call", ["name": "inspect"])
        try #require(response["isError"] as? Bool != true)
        return try JSONDecoder().decode(Snapshot.self, from: Data(content(response).utf8))
    }

    struct Editors: Decodable {
        struct Site: Decodable {
            struct Field: Decodable {
                let name, value: String
                let overridden: Bool
            }
            let id, model: String
            let fields: [Field]
        }
        let file, revision: String
        let editors: [Site]
    }

    func editors() throws -> Editors {
        let response = try rpc("tools/call", ["name": "inspect", "arguments": ["view": "editors"]])
        try #require(response["isError"] as? Bool != true)
        return try JSONDecoder().decode(Editors.self, from: Data(content(response).utf8))
    }

    func set(_ revision: String, site: String, field: String, value: String, accepted: Bool = true) throws {
        let args = ["revision": revision, "site": site, "field": field, "value": value]
        let result = try rpc("tools/call", ["name": "replace_source", "arguments": args])
        let rejected = result["isError"] as? Bool ?? false
        try #require(rejected != accepted, "Unexpected field edit decision")
    }

    func replace(_ revision: String, with source: String, accepted: Bool = true) throws {
        let result = try rpc("tools/call", replacement(revision, source))
        let rejected = result["isError"] as? Bool ?? false
        try #require(rejected != accepted, "Unexpected replacement decision")
    }

    /// Withhold the final newline until *after* the user revokes editing.
    /// A helper that exits immediately or discards the request must give
    /// no reply, even for a current revision.
    func verifyDisconnect(_ ui: LinuxDesktop, revision: String, source: String, revoke: () throws -> Void) throws {
        try write(request("tools/call", replacement(revision, source)), terminated: false)
        try revoke()
        // A helper may have already closed stdin. Allow EPIPE only for
        // this delimiter, restoring normal signal handling immediately.
        let previous = signal(SIGPIPE, SIG_IGN)
        let written = Glibc.write(input.fileHandleForWriting.fileDescriptor, "\n", 1)
        let disconnected = written == -1 && errno == EPIPE
        signal(SIGPIPE, previous)
        try #require(written == 1 || disconnected)
        try ui.wait("disconnected helper exit", seconds: 5) { !helper.isRunning }
        let remaining = try output.fileHandleForReading.readToEnd() ?? Data()
        try #require(remaining.isEmpty, "Disconnected helper still served a pending edit")
        try Self.expectDisabled(ui)
    }

    private func content(_ result: Object) throws -> String {
        let messages = try #require(result["content"] as? [Object])
        return try #require(messages.first?["text"] as? String)
    }

    private func replacement(_ revision: String, _ source: String) -> Object {
        ["name": "replace_source", "arguments": ["revision": revision, "source": source]]
    }

    private func request(_ method: String, _ params: Object) -> Object {
        sequence += 1
        return ["jsonrpc": "2.0", "id": sequence, "method": method, "params": params]
    }

    private func write(_ message: Object, terminated: Bool = true) throws {
        var bytes = try JSONSerialization.data(withJSONObject: message)
        if terminated { bytes.append(10) }
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    private func rpc(_ method: String, _ params: Object) throws -> Object {
        try write(request(method, params))
        let reader = output.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let deadline = ContinuousClock.now + .seconds(12)
        var bytes = Data()
        while bytes.last != 10 {
            try #require(ContinuousClock.now < deadline, "No complete reply for \(method)")
            let ready = poll(&descriptor, 1, 100)
            if ready == -1 && errno == EINTR { continue }
            try #require(ready >= 0)
            if ready == 0 { continue }
            let chunk = reader.availableData
            try #require(!chunk.isEmpty, "The desktop helper closed unexpectedly")
            bytes.append(chunk)
            try #require(bytes.count <= 1_048_576)
        }
        let object = try JSONSerialization.jsonObject(with: bytes)
        let envelope = try #require(object as? Object)
        try #require(envelope["id"] as? Int == sequence)
        try #require(envelope["error"] == nil)
        return try #require(envelope["result"] as? Object)
    }
}
