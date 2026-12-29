import Foundation
import ShakerDocument
import ShakerScene

// Run with swift run so Scene.swift and the copy saved in the project match.
struct Request: Decodable {
    let output: String
    let previous: String?
    let inputs: [String: Float]?
}

do {
    let request = try JSONDecoder().decode(Request.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let previous = try request.previous.map { try Document.read(Data(contentsOf: URL(fileURLWithPath: $0))) }
    let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
        "Scene.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)
    let scene = try SceneInputs.evaluate(
        makeScene, values: request.inputs ?? [:], restoring: previous?.scene.inputs ?? [])
    var project = previous ?? Document(scene)
    try Edit.reconcile(scene: scene, swift: source).apply(to: &project)
    try project.encoded().write(to: URL(fileURLWithPath: request.output), options: .withoutOverwriting)
    print(String(decoding: try JSONEncoder().encode(project.scene.inputs), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
