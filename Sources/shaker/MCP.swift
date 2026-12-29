import ArgumentParser
import Foundation
import ShakerAutomation
import ShakerDocument
import ShakerGLTF
import ShakerOffline
import ShakerWorkspace

struct MCP: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "mcp", abstract: "Serve a selected project over MCP stdio.")
    @Argument(help: "Project file or directory.") var path: String = "."

    mutating func run() async throws {
        let session = try AgentSession(url: URL(fileURLWithPath: path))
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        var line = Data()
        while true {
            let chunk = input.availableData
            if chunk.isEmpty { return }
            for byte in chunk {
                if byte == 10 {
                    if let reply = try await session.receive(line) {
                        try output.write(contentsOf: reply + Data([10]))
                    }
                    line.removeAll(keepingCapacity: true)
                } else {
                    guard line.count < AgentSession.maxRequest else { throw ValidationError("Request exceeds 1 MiB.") }
                    line.append(byte)
                }
            }
        }
    }
}

/// One session owns one entry. Tool arguments never supply filesystem paths.
/// The opaque revision identifies exactly the bytes the caller last read.
actor AgentSession {
    static let maxRequest = 1024 * 1024
    private typealias Object = [String: Any]
    private var project: ProjectFile
    private var revision = UUID().uuidString
    private var initialized = false

    init(url: URL) throws { project = try ProjectFile(opening: url) }

    private var tools: [Object] {
        func tool(_ name: String, _ summary: String, _ properties: Object = [:], _ required: [String] = []) -> Object {
            ["name": name, "description": summary, "inputSchema": [
                "type": "object", "properties": properties, "additionalProperties": false, "required": required
            ] as Object]
        }
        let string = ["type": "string"]
        let read = tool("inspect", "Get current revision and Swift source or scene state.",
                        project.isSwift ? [:] : ["path": string])
        if project.isSwift {
            return [read, tool("replace_source", "Save UTF-8 Swift source without running it.",
                               ["revision": string, "source": string], ["revision", "source"])]
        }
        return [
            read,
            tool("edit", "Apply a Shaker edit batch to the scene and save it atomically.", [
                "revision": string, "edits": ["type": "array", "items": ["type": "object"], "minItems": 1,
                                             "maxItems": 64] as Object
            ], ["revision", "edits"]),
            tool("render", "Preview a PNG. Optional focus is a node path.", ["focus": string]),
            tool("export_glb", "Return the selected scene as a base64 GLB resource.")
        ]
    }

    func receive(_ bytes: Data) async throws -> Data? {
        func response(_ id: Any, _ key: String, _ result: Object) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, key: result])
        }
        func fault(_ code: Int, _ message: String, id: Any = NSNull()) throws -> Data {
            try response(id, "error", ["code": code, "message": message])
        }
        guard bytes.count <= Self.maxRequest,
              let value = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) else {
            return try fault(-32700, "Parse error")
        }
        guard let request = value as? Object, request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else { return try fault(-32600, "Invalid Request") }
        guard let id = request["id"] else { return nil }
        guard id is String || id is Int else { return try fault(-32600, "Invalid id") }
        let params = request["params"] as? Object ?? [:]
        let result: Object
        switch method {
        case "initialize":
            guard let requested = params["protocolVersion"] as? String else {
                return try fault(-32602, "Expected protocolVersion", id: id)
            }
            let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            initialized = true
            result = ["protocolVersion": versions.contains(requested) ? requested : versions[0],
                      "capabilities": ["tools": ["listChanged": false]],
                      "serverInfo": ["name": "shaker", "version": "1"]]
        case "ping": result = [:]
        case "tools/list" where initialized: result = ["tools": tools]
        case "tools/call" where initialized:
            guard let name = params["name"] as? String,
                  let tool = tools.first(where: { $0["name"] as? String == name }),
                  let schema = tool["inputSchema"] as? Object,
                  let fields = schema["properties"] as? Object,
                  let required = schema["required"] as? [String],
                  let args = (params["arguments"] ?? Object()) as? Object,
                  Set(args.keys).isSubset(of: fields.keys), Set(required).isSubset(of: args.keys),
                  args.allSatisfy({ $0.key == "edits" ? $0.value is [Object] : $0.value is String })
            else { return try fault(-32602, "Unknown tool or invalid arguments", id: id) }
            do {
                result = ["content": [try await call(name, args)]]
            } catch {
                result = ["isError": true, "content": [["type":"text", "text":String(describing:error)]]]
            }
        default: return try fault(-32601, "Method not found or session not initialized", id: id)
        }
        return try response(id,"result",result)
    }

    private func call(_ name: String, _ args: Object) async throws -> Object {
        if try project.refresh() { revision = UUID().uuidString }
        func text(_ object: Object) throws -> Object {
            let data = try JSONSerialization.data(withJSONObject: object)
            guard data.count <= 4 * Self.maxRequest else { throw ValidationError("Result exceeds 4 MiB.") }
            return ["type":"text","text":String(decoding:data,as:UTF8.self)]
        }
        if name == "inspect" {
            var info: Object = ["file":project.file.lastPathComponent, "revision":revision]
            if project.isSwift {
                info["source"] = String(decoding: project.original, as: UTF8.self)
            } else {
                let scene = try Document.read(project.original).scene
                let inspection = try Inspection(scene, path: args["path"] as? String)
                info["scene"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(inspection))
            }
            return try text(info)
        }
        if name == "render" {
            let scene = try Document.read(project.original).scene
            let preview = try Preview(scene, focus: args["focus"] as? String,
                                      options: RenderOptions(width: 480, height: 320, samples: 1, workers: 2))
            let image = try await preview.render(angle: 0)
            return ["type":"image", "mimeType":"image/png", "data":image.png().base64EncodedString()]
        }
        if name == "export_glb" {
            let doc = try Document.read(project.original)
            let glb = try GLTF.binary(doc.scene, animation:doc.animation)
            guard glb.count <= 16 * Self.maxRequest else { throw ValidationError("Use shaker export for large models.") }
            return ["type":"resource","resource":["uri":"shaker://project/scene.glb",
                    "mimeType":"model/gltf-binary", "blob":glb.base64EncodedString()]]
        }
        guard args["revision"] as? String == revision else { throw ProjectError.conflict }
        var candidate = project
        if let source = args["source"] as? String {
            candidate.draft = Data(source.utf8)
        } else {
            guard let edits = args["edits"] as? [Object], (1...64).contains(edits.count) else {
                throw ValidationError("Provide 1 to 64 edits.")
            }
            let batch = try JSONDecoder().decode([Edit].self, from: JSONSerialization.data(withJSONObject: edits))
            var editor = try Editor(Document.read(candidate.original))
            try editor.apply(batch)
            candidate.draft = try editor.document.encoded()
        }
        try candidate.save()
        project = candidate
        revision = UUID().uuidString
        return try text(["revision":revision, "file":project.file.lastPathComponent])
    }
}
