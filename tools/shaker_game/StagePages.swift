// Assemble just the player overlay. Never read a prior Pages deployment.
import ArgumentParser
import Foundation

@main
struct StagePages: ParsableCommand {
    @Option var output: String
    @Option var reactor: String
    @Option var ftlsLicense: String
    @Option var manifest: String
    @Argument var sources: [String]

    struct Pin: Decodable { let reactorSHA256: String }

    func run() throws {
        let files = FileManager.default
        let root = URL(fileURLWithPath: output)
        let play = root.appendingPathComponent("play")
        try files.createDirectory(at: play, withIntermediateDirectories: true)
        // Read and write bytes to avoid shipping Bazel's input symlinks.
        for path in sources + [ftlsLicense] {
            let source = URL(fileURLWithPath: path)
            let name = path == ftlsLicense ? "FTLS-LICENSE.txt" : source.lastPathComponent
            var data = try Data(contentsOf: source)
            if name == "index.html" {
                let html = String(decoding: data, as: UTF8.self)
                data = Data(html.replacingOccurrences(of: #"data-runtime="local""#,
                                                       with: #"data-runtime="pages""#).utf8)
            }
            try data.write(to: play.appendingPathComponent(name), options: .withoutOverwriting)
        }
        let pin = try JSONDecoder().decode(Pin.self, from: Data(contentsOf: play.appendingPathComponent("ftls.json")))
        let digest = pin.reactorSHA256
        guard digest.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw ValidationError("Invalid FTLS digest")
        }
        let folder = root.appendingPathComponent("runtime/ftls/" + digest)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: reactor)).write(to: folder.appendingPathComponent("ftls.wasm"))

        // Compare the complete inventory, including relative paths, to the
        // reviewed manifest. Only hash files we just staged.
        let paths = try files.subpathsOfDirectory(atPath: root.path).filter {
            var directory: ObjCBool = false
            return files.fileExists(atPath: root.appendingPathComponent($0).path, isDirectory: &directory)
                && !directory.boolValue
        }.sorted()
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        process.currentDirectoryURL = root
        process.arguments = ["--"] + paths
        process.standardOutput = pipe
        try process.run()
        let actual = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let expected = try Data(contentsOf: URL(fileURLWithPath: manifest))
        let runtimeLine = Data("\(digest)  runtime/ftls/\(digest)/ftls.wasm\n".utf8)
        guard process.terminationStatus == 0, actual == expected, actual.range(of: runtimeLine) != nil else {
            throw ValidationError("Player differs from the reviewed inventory. Actual files\n" +
                                  String(decoding: actual, as: UTF8.self))
        }
    }
}
