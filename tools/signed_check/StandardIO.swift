import Foundation

enum StandardIO {
    static let counter = #"""
        import SwiftUI
        struct CounterScreen: View {
            @State private var count = 0
            var body: some View {
                VStack {
                    Text("Tapped \(count) times")
                    Button("Tap me") { count += 1 }
                }
            }
        }
        """#

    static func counterInput() throws -> Data {
        let request: [String: Any] = ["source": counter, "state": [], "frames": 0, "start": false,
                                     "screen": ["values": [String: Int]()]]
        let packet = try JSONSerialization.data(withJSONObject: request) + Data([10])
        return packet + packet
    }

    static func preview(_ result: Result) throws {
        try result.requireSuccess("game-worker")
        struct Reply: Decodable {
            struct Screen: Decodable {
                struct Frame: Decodable {
                    let state: [String: Int]
                    let compileMS: Double
                }
                let _0: Frame
            }
            let screen: Screen
        }
        let frames = try result.output.split(separator: "\n").map {
            try JSONDecoder().decode(Reply.self, from: Data($0.utf8)).screen._0
        }
        guard frames.count == 2, frames.allSatisfy({ $0.state == ["count": 0] }), frames[1].compileMS == 0 else {
            throw Failure("The worker did not reuse Counter")
        }
    }

    static let handshake = Data("""
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"release-check","version":"1"},"capabilities":{}}}
        {"jsonrpc":"2.0","method":"notifications/initialized"}
        {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"inspect","arguments":{}}}

        """.utf8)

    static func disabled(_ result: Result) throws {
        try result.requireSuccess("disabled --mcp")
        guard result.output.isEmpty, result.errors.contains("Open Shaker") else {
            throw Failure("Expected the disabled --mcp helper to give setup instructions only")
        }
    }

    typealias Object = [String: Any]

    struct Call {
        enum Outcome { case success, rejected, unavailable }
        let name: String
        let arguments: Object
        let expected: Outcome

        init(_ name: String, _ arguments: Object = [:], _ expected: Outcome = .success) {
            self.name = name
            self.arguments = arguments
            self.expected = expected
        }
    }

    static func input(_ calls: [Call]) throws -> Data {
        var input = handshake
        for (index, call) in calls.enumerated() {
            let parameters: Object = ["name": call.name, "arguments": call.arguments]
            let request: Object = ["jsonrpc": "2.0", "id": index + 4, "method": "tools/call", "params": parameters]
            input.append(try JSONSerialization.data(withJSONObject: request))
            input.append(10)
        }
        return input
    }

    /// Each helper reopens the real app's stdio bridge. Check the active
    /// document before the batch and the outcome of every operation.
    @discardableResult
    static func connected(_ result: Result, source: String, preview: Bool = false, calls: [Call] = []) throws -> [Object] {
        try result.requireSuccess("connected --mcp")
        let lines = result.output.split(separator: "\n")
        func reply(_ index: Int, unavailable: Bool = false) throws -> Object {
            guard let envelope = try JSONSerialization.jsonObject(with: Data(lines[index].utf8)) as? Object,
                  envelope["jsonrpc"] as? String == "2.0", envelope["id"] as? Int == index + 1 else {
                throw Failure("Unexpected MCP envelope for request \(index + 1)")
            }
            if unavailable {
                guard envelope["result"] == nil, let error = envelope["error"] as? Object,
                      error["code"] as? Int == -32602 else { throw Failure("Unexpected access to a disabled MCP tool") }
                return [:]
            }
            guard envelope["error"] == nil, let value = envelope["result"] as? Object else {
                throw Failure("Unexpected MCP result for request \(index + 1)")
            }
            return value
        }
        let expected = ["inspect", "replace_source"] + (preview ? ["run", "tap"] : [])
        guard lines.count == 3 + calls.count, try (reply(0)["serverInfo"] as? Object)?["name"] as? String == "shaker",
              let tools = try reply(1)["tools"] as? [Object], tools.count == expected.count else {
            throw Failure("Unexpected MCP reply count, server or grants")
        }
        for (i, name) in expected.enumerated() {
            guard tools[i]["name"] as? String == name, let hints = tools[i]["annotations"] as? Object,
                  hints["readOnlyHint"] as? Bool == (i == 0) else { throw Failure("Incorrect MCP tools or permissions") }
        }
        var pages: [Object] = []
        for (i, call) in ([Call("inspect")] + calls).enumerated() {
            let result = try reply(i + 2, unavailable: call.expected == .unavailable)
            if call.expected == .unavailable { pages.append([:]); continue }
            guard (result["isError"] as? Bool ?? false) == (call.expected == .rejected),
                  let content = result["content"] as? [Object], content.count == 1,
                  let text = content[0]["text"] as? String, !text.isEmpty else {
                throw Failure("Unexpected result for \(call.name) at request \(i + 3)")
            }
            if call.expected == .rejected { pages.append([:]); continue }
            guard let page = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object else {
                throw Failure("Unexpected payload for \(call.name)")
            }
            if call.name == "inspect", !preview, page["active"] != nil || page["liveFunction"] != nil {
                throw Failure("An editing-only client saw a running preview")
            }
            pages.append(page)
        }
        guard pages[0]["source"] as? String == source else { throw Failure("Unexpected active source over stdio") }
        return pages
    }
}
