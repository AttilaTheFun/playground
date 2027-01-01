import ArgumentParser
import Foundation
import LivingRoom
import PocketWatch
import ShakerScene
import ShakerWorkspace

@main
struct ExportStudioContexts: ParsableCommand {
    @Option(help: "A new, absolute directory for the two saved poses.")
    var output: String

    func run() throws {
        let manager = FileManager.default
        guard output.hasPrefix("/"), !manager.fileExists(atPath: output) else {
            throw ValidationError("Use a new output directory with an absolute path.")
        }
        let root = URL(fileURLWithPath: output, isDirectory: true)
        let archive = URL(fileURLWithPath: "shared/app/Examples.zip")
        let files = try ProjectBundle.files(in: Data(contentsOf: archive))

        func capture(_ module: String, file: String, member: String, assembly: Node?,
                     editableRoot: String? = nil, including names: [String]) throws -> (String, Data) {
            guard let assembly else { throw ValidationError("Missing \(module) assembly.") }
            let path = "Sources/" + module
            let model = path + "/" + file
            let author = "Sources/SceneEditors/Scenes.swift"
            let inputs = files.filter { key, _ in
                key == author || (key.hasPrefix(path + "/") && key.hasSuffix(".swift"))
            }
            guard inputs[author] != nil, inputs[model] != nil else {
                throw ValidationError("Missing the editor or model for \(module).")
            }
            let sources = try inputs.mapValues { bytes in
                guard let text = String(data: bytes, encoding: .utf8) else {
                    throw ValidationError("Invalid UTF-8 in the \(module) sources.")
                }
                return text
            }
            let resource = "Resources/\(module)/Studio/\(module).\(member).json"
            func export() throws -> Data {
                try StudioCompanion.capture(assembly, editableRoot: editableRoot, including: names,
                                            resource: resource, modelPath: model, sources: sources)
            }
            let result = try export()
            guard try export() == result else { throw ValidationError("Unstable pose for \(module).") }
            return (resource, result)
        }

        let poses = try [
            capture("LivingRoom", file: "LivingRoom.swift", member: "table",
                    assembly: LivingRoom.scene().node(at: "seating/table"),
                    including: ["coffee-table", "espresso", "sprigs"]),
            capture("PocketWatch", file: "WatchCase.swift", member: "housing",
                    assembly: PocketWatch.scene().node(at: "watch"), editableRoot: "case",
                    including: ["dial", "movement", "hands", "crown"]),
        ]
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        for (path, bytes) in poses {
            let destination = root.appendingPathComponent(path)
            try manager.createDirectory(at: destination.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
            try bytes.write(to: destination, options: .withoutOverwriting)
            print("\(destination.path) (\(bytes.count) bytes)")
        }
    }
}
