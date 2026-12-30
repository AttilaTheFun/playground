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

    static func connected(_ result: Result, source: String) throws {
        try result.requireSuccess("connected --mcp")
        typealias Object = [String: Any]
        let lines = result.output.split(separator: "\n")
        func reply(_ index: Int) throws -> Object {
            guard let envelope = try JSONSerialization.jsonObject(with: Data(lines[index].utf8)) as? Object,
                  envelope["jsonrpc"] as? String == "2.0", envelope["id"] as? Int == index + 1,
                  envelope["error"] == nil, let value = envelope["result"] as? Object else {
                throw Failure("Unexpected MCP reply")
            }
            return value
        }
        guard lines.count == 3, try (reply(0)["serverInfo"] as? Object)?["name"] as? String == "shaker",
              let tools = try reply(1)["tools"] as? [Object], tools.count == 2 else {
            throw Failure("Expected three MCP replies, with only the editing tools")
        }
        for (i, name) in ["inspect", "replace_source"].enumerated() {
            guard tools[i]["name"] as? String == name, let hints = tools[i]["annotations"] as? Object,
                  hints["readOnlyHint"] as? Bool == (i == 0) else { throw Failure("Incorrect MCP tools or permissions") }
        }
        let inspection = try reply(2)
        guard inspection["isError"] as? Bool != true, let content = inspection["content"] as? [Object],
              let text = content.first?["text"] as? String,
              let draft = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object,
              draft["source"] as? String == source else { throw Failure("MCP did not see the selected project's source") }
    }
}
