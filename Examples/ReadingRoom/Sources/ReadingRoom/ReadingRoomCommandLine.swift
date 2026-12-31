#if !os(iOS)
import Foundation
import ShakerDocument
import ShakerScene
#if os(macOS)
import Darwin
#endif

// Run with swift run so Scene.swift and the copy saved in the project match.
private struct Request: Decodable {
    let output: String
    let previous: String?
    let inputs: [String: Float]?
}

private func export(_ data: Data) throws {
    let request = try JSONDecoder().decode(Request.self, from: data)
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
}

#if !os(macOS)
@main
#endif
enum ReadingRoomCommandLine {
    static func main() {
        #if os(macOS)
        // A Mac app opened from Finder or Xcode may have a non-terminal
        // stdin. Only consume ready, redirected JSON or an explicit request.
        if !CommandLine.arguments.contains("--export") {
            var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard isatty(STDIN_FILENO) == 0, poll(&input, 1, 0) > 0,
                  input.revents & Int16(POLLIN) != 0 else { return }
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard !data.isEmpty else { return }
            run(data)
        }
        #endif
        run(FileHandle.standardInput.readDataToEndOfFile())
    }

    private static func run(_ data: Data) -> Never {
        do {
            try export(data)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
}
#endif
