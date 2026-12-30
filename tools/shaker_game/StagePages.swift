// Assemble just the player overlay. Never read a prior Pages deployment.
import ArgumentParser
import Foundation

@main
struct StagePages: ParsableCommand {
    @Option var output: String
    @Option var reactor: String
    @Option var retainedPin: [String] = []
    @Option var retainedReactor: [String] = []
    @Option var ftlsLicense: String
    @Option var manifest: String
    @Argument var sources: [String]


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
        func stage(_ binary: String, pin: URL) throws {
            let digest = try JSONDecoder().decode(PlayerInventory.Pin.self, from: Data(contentsOf: pin)).reactorSHA256
            guard digest.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw ValidationError("Invalid FTLS digest")
            }
            let folder = root.appendingPathComponent("runtime/ftls/" + digest)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(contentsOf: URL(fileURLWithPath: binary))
                .write(to: folder.appendingPathComponent("ftls.wasm"), options: .withoutOverwriting)
        }
        try stage(reactor, pin: play.appendingPathComponent("ftls.json"))
        guard retainedReactor.count == retainedPin.count else { throw ValidationError("Missing retained compiler") }
        for (binary, metadata) in zip(retainedReactor, retainedPin) {
            try stage(binary, pin: URL(fileURLWithPath: metadata))
        }

        try PlayerInventory.check(root, folders: [""], manifest: manifest)
    }
}
