import Foundation

// Called by desktop_preview.cjs. Use the application compiler's own frontend
// and linker arguments. Only these fixed test sources enter the compiler.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
let output = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
guard let compiler = BundledToolchain.at(root) else { fatalError("Missing desktop toolchain") }

func compile(_ name: String, files: [(String, String)], libraries: [(String, String)] = []) throws {
    let folder = output.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let inputs = try files.map { filename, source in
        let file = folder.appendingPathComponent(filename)
        try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        return file
    }
    let modules = try libraries.map { name, source in
        let file = folder.appendingPathComponent(name + ".swift")
        try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        return CompilerArguments.Library(name: name, files: [file])
    }
    let process = SceneProcess()
    var stage: String?
    let module = try compiler.compile(files: inputs, libraries: modules, sdk: sdk, temporaryRoot: output) { tool, args, env in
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

    // Two real Swift modules with transitive imports. The chosen body
    // needs a view from one and its state-dependent text from the other.
    let imported = """
    import SwiftUI
    import Cards
    #Preview("Card") { EveningCard() }
    #Preview("Card") { Text("Wrong alternative") }
    """
    let library = """
    import SwiftUI
    import Messages
    public struct EveningCard: View {
        @State private var opened = false
        public init() {}
        public var body: some View {
            VStack {
                Text("Evening in the preview")
                if opened { Text(note) }
                Button("Open note") { opened = true }
            }
        }
    }
    """
    let selected = try ProjectPreview.preview(imported, index: 0)
    try compile("graph", files: [("Preview.swift", selected.source)], libraries: [
        ("Messages", "public let note = \"A note from the companion view\""),
        ("Cards", library),
    ])
} catch let error as CompileError {
    print(error.diagnostics)
    exit(1)
}
