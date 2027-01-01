import Foundation
import Testing

@Suite(.serialized, .timeLimit(.minutes(2)))
struct AndroidProductTests {
    @Test func rejectInvalidPlansBeforeInvokingTools() throws {
        typealias Compiler = AndroidCompiler
        let bad = BrowserProgram.Module(name: "../App", count: 1)
        func check(_ module: BrowserProgram.Module, main: Int32? = nil) throws {
            let value = BrowserProgram.Snapshot(files: ["print(0)"], modules: [module])
            let encoded = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            _ = try Compiler.bundles(Compiler.graph(encoded, library: nil, main: main))
        }
        #expect(throws: CompileError.self) { try check(bad) }
        #expect(throws: CompileError.self) { try check(.init(name: "Demo", count: 2)) }
        #expect(throws: CompileError.self) { try check(.init(name: "Demo", count: 1), main: 1) }
        for path in ["", "../Secret", "etc//name", "/absolute", "a\\file", "a/.git/config"] {
            #expect(throws: CompileError.self) {
                try check(.init(name: "Demo", count: 1, resources: [.init(path: path, data: "")]))
            }
        }
    }

    #if os(Linux) || os(macOS)
    private struct Event: Decodable {
        var stream: Int?
        var text: String?
        var exitCode: Int?
        var waiting: Bool?
        var failure: String?
    }

    @MainActor
    private func compile(_ action: BrowserProgram.Action, in folder: BrowserFolder, at root: URL,
                         published: inout Data, expectFailure: Bool = false) async throws -> AndroidCompiler.Product {
        let tools = URL(fileURLWithPath: "shared/compiler/toolchain/shaker_toolchain")
        let bundled = try #require(BundledToolchain.at(tools))
        let sdk = URL(fileURLWithPath: "apple/shaker_ios_application/shaker_sdk")
        let compiler = AndroidCompiler(configuration: .init(
            work: root.path, sdk: sdk.path, sysroot: bundled.paths.wasiSDK, resourceDir: bundled.paths.swiftStatic,
            server: bundled.paths.pluginServer, plugins: bundled.paths.plugins))
        let driver = SceneProcess()
        let program = try await BrowserProgram(action, in: folder)
        do {
            return try await compiler.build(program.source, library: program.libraryModule, main: program.commandMain,
                invoke: { id, link, arguments in
                    var env = ["HOME": root.path, "TMPDIR": root.path]
                    #if os(Linux)
                    env["LD_LIBRARY_PATH"] = tools.deletingLastPathComponent().appendingPathComponent("lib").path
                        + ":/usr/lib/swift/linux:/usr/lib/swift/host"
                    #endif
                    let result = driver.run(link ? bundled.linker : bundled.frontend, arguments, env)
                    // Match ShakerServices.compilerStep on the device.
                    let directory = root.appendingPathComponent("package-\(id)").path
                    let output = result.output.replacingOccurrences(of: directory + "/", with: "")
                    return result.status == 0 ? "" : (output.isEmpty ? "Compiler failed" : output)
                }, publish: { id in
                    published = try Data(contentsOf: root.appendingPathComponent("package-\(id)/UserApp.wasm"))
                })
        } catch let error as CompileError {
            if !expectFailure { Issue.record("\(error.diagnostics)") }
            throw CompileError(diagnostics: program.diagnostics(error.diagnostics))
        }
    }

    @MainActor
    @Test func newToolkitBuildsAllProductsAndReadsItsBundledGreeting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let folder = try await BrowserFolder.create(named: "Labels", template: .toolkit, in: root,
                                                    sources: AndroidSources(root: root).sources)
        let selected = await folder.select(folder.selected)
        try #require(selected && folder.product == "MyApp")
        try #require(folder.path == "Sources/MyApp/App.swift")
        var published = Data()
        func build(_ action: BrowserProgram.Action) async throws -> AndroidCompiler.Product {
            try await compile(action, in: folder, at: root, published: &published)
        }
        guard case .application = try await build(.product("MyApp")) else { throw BrowserProgram.Issue.changed }
        #expect(published.starts(with: [0, 97, 115, 109]))
        try #require(folder.chooseProduct("ProjectLibrary"))
        guard case let .library(library) = try await build(.product("ProjectLibrary")) else {
            throw BrowserProgram.Issue.changed
        }
        #expect(!library.module.isEmpty && !library.object.isEmpty)
        try #require(folder.chooseProduct("MyCLI"))
        // Preview uses the open source's target even while Run points at a CLI.
        published = Data()
        guard case .application = try await build(.preview(0)) else { throw BrowserProgram.Issue.changed }
        #expect(published.starts(with: [0, 97, 115, 109]))
        guard case let .command(wasm, resources) = try await build(.product("MyCLI")) else {
            throw BrowserProgram.Issue.changed
        }
        let host = AndroidCommand()
        defer { host.stop(id: "cli") }
        host.prepare(id: "cli", wasm: wasm, resources: resources)
        try #require(host.start(id: "cli", title: "MyCLI"))
        var output = ""
        reading: while true {
            let json = try await host.next(id: "cli")
            for event in try JSONDecoder().decode([Event].self, from: Data(json.utf8)) {
                if let failure = event.failure { Issue.record("\(failure)"); break reading }
                output += event.text ?? ""
                if event.waiting == true {
                    #expect(output == "Enter your name\n")
                    try #require(host.input(id: "cli", line: "Sam", eof: false))
                }
                if let status = event.exitCode { #expect(status == 0); break reading }
            }
        }
        #expect(output == "Enter your name\nHello, Sam!\n")
    }

    /// Keep the Android product planner, shared compiler arguments, SDK,
    /// modules and WASI interpreter. Substitute only the host's process
    /// launcher for Android's ProcessBuilder and native tool binaries.
    @MainActor
    @Test func buildPackageAndUseInteractiveTerminal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let manifest = """
        import PackageDescription
        let package = Package(name: "Swatches", products: [
            .executable(name: "Drawing", targets: ["Drawing"]),
            .executable(name: "Prompt", targets: ["Prompt"]),
            .executable(name: "Greeting", targets: ["Greeting"]),
            .executable(name: "Broken", targets: ["Broken"]),
            .library(name: "Palette", targets: ["Palette"])
        ], targets: [
            .target(name: "Colors", resources: [.copy("Data")]),
            .target(name: "Palette", dependencies: ["Colors"]),
            .executableTarget(name: "Drawing", dependencies: ["Palette"]),
            .executableTarget(name: "Greeting"),
            .executableTarget(name: "Broken", dependencies: ["Palette"]),
            .executableTarget(name: "Prompt", dependencies: ["Palette"])
        ])
        """
        let input = [
            "Package.swift": manifest,
            "Sources/Colors/Data/Name.txt": "Lagoon",
            "Sources/Colors/Color.swift": """
            import Foundation
            public let color = (try? String(contentsOf: Bundle.module.url(forResource: "Name",
                withExtension: "txt", subdirectory: "Data")!, encoding: .utf8)) ?? "Missing"
            """,
            "Sources/Palette/Palette.swift": "import Colors\npublic let swatch = color",
            "Sources/Greeting/Entry.swift": """
            @main struct Greeting {
                static func main() { print("Hello from @main") }
            }
            """,
            "Sources/Broken/App.swift": """
            import SwiftUI
            import Palette
            @main struct Broken: App {
                var body: some Scene { WindowGroup { Text(unknownSwatch) } }
            }
            """,
            "Sources/Drawing/App.swift": """
            import SwiftUI
            import Palette
            @main struct Drawing: App {
                var body: some Scene { WindowGroup { Text(swatch) } }
            }
            #Preview { Text(swatch) }
            """,
            "Sources/Prompt/main.swift": """
            import Palette
            import WASILibc
            print("Name?")
            guard let name = readLine() else { print("EOF"); exit(0) }
            fputs("diagnostic\\n", stderr)
            print(swatch + " " + name)
            exit(7)
            """,
        ]
        let archive = try ProjectExport.zip(input.mapValues { Data($0.utf8) })
        let package = try BrowserPackage(archive)
        let folder = try await package.copy(in: root, sources: AndroidSources(root: root).sources)
        let selected = await folder.select(try #require(folder.paths.firstIndex(of: "Sources/Drawing/App.swift")))
        try #require(selected)
        var published = Data()
        func build(_ action: BrowserProgram.Action, expectFailure: Bool = false) async throws -> AndroidCompiler.Product {
            try await compile(action, in: folder, at: root, published: &published, expectFailure: expectFailure)
        }
        folder.chooseProduct("Drawing")
        guard case .application = try await build(.product("Drawing")) else { throw BrowserProgram.Issue.changed }
        let app = published
        #expect(app.starts(with: [0, 97, 115, 109]))
        folder.chooseProduct("Broken")
        do {
            _ = try await build(.product("Broken"), expectFailure: true)
            Issue.record("A missing Swift declaration should fail compilation.")
        } catch let error as CompileError {
            #expect(error.diagnostics.contains("unknownSwatch"))
            #expect(error.diagnostics.contains("Sources/Broken/App.swift:4:"))
            #expect(!error.diagnostics.contains(root.path))
        }
        #expect(published == app)
        folder.chooseProduct("Palette")
        guard case let .library(library) = try await build(.product("Palette")) else { throw BrowserProgram.Issue.changed }
        #expect(library.dependencies.map(\.name) == ["Colors"])
        #expect(!library.module.isEmpty && !library.object.isEmpty)
        folder.chooseProduct("Prompt")
        guard case let .command(wasm, resources) = try await build(.product("Prompt")) else { throw BrowserProgram.Issue.changed }
        #expect(published == app)
        #expect(resources.first?["Data/Name.txt"] == Data("Lagoon".utf8))
        let host = AndroidCommand()
        folder.chooseProduct("Greeting")
        guard case let .command(greeting, bundles) = try await build(.product("Greeting")) else { throw BrowserProgram.Issue.changed }
        host.prepare(id: "main", wasm: greeting, resources: bundles)
        try #require(host.start(id: "main", title: "Greeting"))
        var text = ""
        reading: while true {
            let json = try await host.next(id: "main")
            for event in try JSONDecoder().decode([Event].self, from: Data(json.utf8)) {
                if let failure = event.failure { Issue.record("\(failure)"); break reading }
                text += event.text ?? ""
                if let code = event.exitCode { #expect(code == 0); break reading }
            }
        }
        #expect(text == "Hello from @main\n")
        host.stop(id: "main")
        #expect(published == app)
        for id in ["line", "stop", "eof"] {
            host.prepare(id: id, wasm: wasm, resources: resources)
            #expect(!host.start(id: "stale", title: "Wrong"))
            try #require(host.start(id: id, title: "Prompt"))
            var output = "", errors = ""
            events: while true {
                let json = try await host.next(id: id)
                let events = try JSONDecoder().decode([Event].self, from: Data(json.utf8))
                for event in events {
                    if let failure = event.failure {
                        Issue.record("\(failure)")
                        break events
                    }
                    if event.stream == 1 { output += event.text ?? "" }
                    if event.stream == 2 { errors += event.text ?? "" }
                    if event.waiting == true {
                        #expect(output == "Name?\n")
                        host.stop(id: "stale")
                        #expect(!host.input(id: "stale", line: "wrong", eof: false))
                        if id == "stop" { host.stop(id: id); break events }
                        try #require(host.input(id: id, line: "Ada", eof: id == "eof"))
                    }
                    if let exitCode = event.exitCode {
                        #expect(exitCode == (id == "line" ? 7 : 0))
                        break events
                    }
                }
            }
            host.stop(id: id)
            #expect(!host.input(id: id, line: "late", eof: false))
            #expect(output == "Name?\n" + (id == "line" ? "Lagoon Ada\n" : id == "eof" ? "EOF\n" : ""))
            #expect(errors == (id == "line" ? "diagnostic\n" : ""))
        }
        #expect(!((try FileManager.default.contentsOfDirectory(atPath: root.path)).contains { $0.hasPrefix("package-") }))
    }
    #endif
}
