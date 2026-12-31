import Foundation

// Called by desktop_preview.cjs. Use the application compiler's own frontend
// and linker arguments. Only these fixed test sources enter the compiler.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
let output = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
guard let compiler = BundledToolchain.at(root) else { fatalError("Missing desktop toolchain") }

func compile(_ name: String, files: [(String, String)]) throws {
    let folder = output.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let inputs = try files.map { filename, source in
        let file = folder.appendingPathComponent(filename)
        try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        return file
    }
    let process = SceneProcess()
    var stage: String?
    let module = try compiler.compile(files: inputs, sdk: sdk, temporaryRoot: output) { tool, args, env in
        if tool == compiler.frontend, let home = env["HOME"] {
            stage = URL(fileURLWithPath: home).lastPathComponent
        }
        var environment = env
        #if os(Linux)
        let library = root.deletingLastPathComponent().appendingPathComponent("lib").path
        environment["LD_LIBRARY_PATH"] = library + ":/usr/lib/swift/linux:/usr/lib/swift/host"
        #endif
        return process.run(tool, args, environment)
    }
    guard let stage, stage.hasPrefix("shaker-build-"), module.range(of: Data(stage.utf8)) == nil else {
        throw CompileError(diagnostics: "Expected a \(name) module free of its compiler staging directory.")
    }
    print("PASS \(name) contains no compiler staging directory")
    try module.write(to: folder.appendingPathComponent("app.wasm"), options: .withoutOverwriting)
    print("Built \(name) from \(inputs.map(\.lastPathComponent).joined(separator: ", ")) (\(module.count) bytes)")
}

do {
    let source = ProjectPreviewFixture.entry
    let card = ProjectPreviewFixture.companion
    let previews = try ProjectPreview.previews(card)
    precondition(previews.map(\.name) == ["Evening"])
    // The picker does not support traits. Neither Run nor a preview
    // selected in a different file should need to compile them.
    let extra = source + """

    #if DEBUG
    #Preview("Debug", traits: .landscapeLeft) { GreetingCard(message: "Debug") }
    #endif
    #Preview(traits: .sizeThatFitsLayout) { GreetingCard(message: "Compact") }
    """
    try compile("app", files: [("main.swift", try ProjectPreview.application(extra)),
                               ("GreetingCard.swift", try ProjectPreview.application(card))])
    try compile("preview", files: [("main.swift", try ProjectPreview.declarations(extra)),
                                   ("GreetingCard.swift", previews[0].source)])

    let standalone = source + "\n" + card
    let single = try ProjectPreview.previews(standalone)
    precondition(single.map(\.name) == ["Morning", "Evening"])
    try compile("standalone", files: [("App.swift", single[1].source)])
} catch let error as CompileError {
    print(error.diagnostics)
    exit(1)
}
