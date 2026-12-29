// Match FTLS Tools/BrowserWorker/Check.swift at b65b2b53, with one extra
// compile step. Swift includes the object name in .swift_modhash. Explicit
// relative outputs keep the reactor identical across Bazel sandboxes.
import ArgumentParser
import Foundation

@main
struct BuildReactor: ParsableCommand {
    @Option var swiftc: String
    @Option var sdk: String
    @Option var output: String
    @Argument var sources: [String]

    func run() throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        let compiler = URL(fileURLWithPath: swiftc)
        let root = URL(fileURLWithPath: sdk).path
        let lib = root + "/swift.xctoolchain/usr/lib"
        let inputs = sources.map { URL(fileURLWithPath: $0).path }.sorted()
        func invoke(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = compiler
            process.currentDirectoryURL = work
            process.arguments = [
                "-j", "1", "-target", "wasm32-unknown-wasip1",
                "-sdk", root + "/WASI.sdk", "-resource-dir", lib + "/swift_static",
                "-static-stdlib", "-Xcc", "-D_WASI_EMULATED_SIGNAL",
                "-module-cache-path", "modules", "-I", ".", "-parse-as-library", "-Osize",
            ] + arguments
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ExitCode.failure }
        }
        for name in ["FTLSCore", "FTLS"] {
            let module = inputs.filter { $0.contains("/Sources/" + name + "/") }
            guard !module.isEmpty else { throw ValidationError("Missing \(name) sources") }
            try invoke(["-whole-module-optimization", "-emit-module", "-module-name", name,
                        "-c", "-o", name + ".o"] + module)
        }
        guard let bridge = inputs.first(where: { $0.hasSuffix("/Tools/BrowserWorker/Bridge.swift") })
        else { throw ValidationError("Missing FTLS browser bridge") }
        try invoke(["-enable-experimental-feature", "Extern", "-module-name", "ftls",
                    "-c", bridge, "-o", "Bridge.o"])
        try invoke([
            "-Xlinker", "--strip-all", "-Xclang-linker", "-resource-dir=" + lib + "/clang",
            "-Xclang-linker", "-mexec-model=reactor", "-Xlinker", "-lwasi-emulated-signal",
            "-Xlinker", "--export=ftls_alloc", "-Xlinker", "--export=ftls_compile",
            "-Xlinker", "-z", "-Xlinker", "stack-size=8388608", "-Xlinker", "--max-memory=134217728",
            "Bridge.o", "FTLSCore.o", "FTLS.o", "-o", URL(fileURLWithPath: output).path,
        ])
    }
}
