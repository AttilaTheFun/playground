import Foundation
import ShakerWorkspace
import Testing

private func exportFolder(_ test: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try test(directory)
}

private extension Data {
    func exportWord(_ offset: Int) -> Int {
        Int(self[offset]) + Int(self[offset + 1]) * 256
    }

    func exportSize(_ offset: Int) -> Int { exportWord(offset) + 65_536 * exportWord(offset + 2) }
}

// Read the central directory and each independent local header. Filenames
// must appear in both, with the same bytes and the right payload size.
private func entries(_ data: Data) throws -> [String: Data] {
    let end = data.count - 22
    #expect(data.exportSize(end) == 0x06054b50)
    var at = data.exportSize(end + 16)
    #expect(at + data.exportSize(end + 12) == end)
    var files: [String: Data] = [:]
    for _ in 0..<data.exportWord(end + 10) {
        #expect(data.exportSize(at) == 0x02014b50)
        let local = data.exportSize(at + 42), name = data.exportWord(at + 28)
        #expect(data.exportSize(local) == 0x04034b50)
        #expect(data.exportWord(local + 6) == 0x0800)
        #expect(data.exportWord(local + 8) == 0)
        #expect(data.exportWord(local + 26) == name)
        let size = data.exportSize(at + 20)
        #expect(data.exportSize(local + 18) == size)
        let label = data[at + 46..<at + 46 + name]
        #expect(label == data[local + 30..<local + 30 + name])
        let offset = local + 30 + name
        files[String(decoding: label, as: UTF8.self)] = Data(data[offset..<offset + size])
        at += 46 + name
    }
    #expect(at == end)
    return files
}

@Test func exportZIPIsPortableAndDeterministic() throws {
    let sample = ["café/a.txt": Data("123456789".utf8), "z": Data()]
    let zip = try ProjectExport.zip(sample)
    #expect(zip.exportSize(14) == 0xcbf43926)
    #expect(try entries(zip) == sample)
    #expect(try ProjectExport.zip(sample) == zip)
    let app = try ProjectExport.zip(sample, executables: ["café/a.txt"])
    let central = app.exportSize(app.count - 6)
    #expect(app.exportWord(central + 40) == 0o100755)
    #expect(throws: ProjectExportError.self) { try ProjectExport.zip(sample, executables: ["missing"]) }
    for name in ["", "/root", "../outside", "x/./a", "folder//name", "x\\file", "C:/file", "a\u{0}b"] {
        #expect(throws: ProjectExportError.self) { try ProjectExport.zip([name: Data()]) }
    }
    #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["File": Data(), "file": Data()]) }
    #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["folder": Data(), "FOLDER/x": Data()]) }
}

@Test func sourceExportReadsOnlyTheSavedCheckoutAndNestedSources() throws {
    try exportFolder { root in
        let files = FileManager.default
        let manifest = Data("#error(\"Export must never evaluate this file\")".utf8)
        let chosen = ["Package.swift": manifest, "Sources/Example.swift": Data("struct Lamp {}".utf8),
                      "Shaker/Package.swift": manifest, "Shaker/Sources/Tile.swift": Data("struct Tile {}".utf8),
                      "SketchCredits.txt": Data("Credits".utf8), "Images/Tile.png": Data([1, 2, 3])]
        for (name, bytes) in chosen.merging([".git/config": Data(), ".build/not.swift": Data(), ".env": Data(),
                                              "private.p12": Data(), "profile.mobileprovision": Data(),
                                              "dist/index.html": Data(), "history.zip": Data()], uniquingKeysWith: { a, _ in a }) {
            let file = root.appendingPathComponent(name)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        }
        try files.createSymbolicLink(at: root.appendingPathComponent("alias.swift"),
                                     withDestinationURL: root.appendingPathComponent("Package.swift"))
        var folder = try #require(try SwiftPackageFolder(opening: root))
        #expect(try entries(ProjectExport.sourceZIP(folder)) == chosen)
        var source = try folder.open("Sources/Example.swift")
        #expect(try entries(ProjectExport.sourceZIP(source)) == ["Example.swift": source.original])
        source.draft = Data("struct New {}".utf8)
        try folder.storeDraft(source, at: "Sources/Example.swift")
        #expect(throws: ProjectExportError.self) { try ProjectExport.sourceZIP(folder) }
        #expect(throws: ProjectExportError.self) { try ProjectExport.sourceZIP(source) }
    }
}

@Test func builtWebsiteTakesOnlyTheRequestedTreeAndRuntime() throws {
    try exportFolder { root in
        let html = Data("<h1>Example</h1>".utf8)
        try html.write(to: root.appendingPathComponent("index.html"))
        try Data("private".utf8).write(to: root.appendingPathComponent("Library.sqlite"))
        try Data("bookmark".utf8).write(to: root.appendingPathComponent(".private.json"))
        #expect(try ProjectExport.website(at: root) == ["index.html": html])
        let wasm = Data([0, 97, 115, 109, 1, 0, 0, 0, 0, 2, 1, 97])
        #expect(throws: ProjectExportError.self) { try ProjectExport.website(runtime: root, wasm: wasm) }
        let scripts = ["dom_renderer", "dom_core", "render_style", "flat_tree", "symbols", "imported_files",
                       "file_system", "network", "haptics", "map_surface", "raster"]
        try FileManager.default.createDirectory(at: root.appendingPathComponent("runtime"), withIntermediateDirectories: false)
        for path in scripts.map({ "runtime/" + $0 + ".js" }) + ["page_dependencies.js", "hot_host.js",
             "swift_ffi_runtime.js", "app_bridge.js", "native_head.js", "runtime/private.js", "MacScene.js"] {
            try Data("// runtime".utf8).write(to: root.appendingPathComponent(path))
        }
        let bundle = try ProjectExport.website(runtime: root, wasm: wasm)
        #expect(bundle.count == 17 && bundle["index.html"] == html && bundle["app.wasm"] == wasm)
        #expect(bundle["native_head.js"] == nil && bundle["runtime/private.js"] == nil && bundle["MacScene.js"] == nil)
        // A custom section may contain arbitrary binary, including bytes
        // that aren't UTF-8. Check the module before any ZIP is produced.
        func module(_ text: String) -> Data {
            let payload = Data([0, 255]) + Data(text.utf8)
            return wasm + Data([0, UInt8(payload.count)]) + payload
        }
        let normal = module("/private/var/automount/\0ABCDEF01")
        #expect(try ProjectExport.website(runtime: root, wasm: normal)["app.wasm"] == normal)
        for text in ["/Users/example/App.swift", "/private/var/automount/\0/private/var/log/example",
                     "build/shaker-build-ABCDEF01/App.swift", "shaker-source-01234567",
                     "shaker-app-\(UUID().uuidString)/ShakerInput1.swift"] {
            do {
                _ = try ProjectExport.website(runtime: root, wasm: module(text))
                Issue.record("Website packaging accepted a private compiler output.")
            } catch ProjectExportError.privateMaterial(let path) {
                #expect(path == "app.wasm")
            }
        }
        #expect(try entries(ProjectExport.zip(bundle)) == bundle)
        let android = try entries(ProjectExport.zip(ProjectNative.android(site: bundle, name: "Postcard")))
        for (path, data) in bundle { #expect(android["app/src/main/assets/site/" + path] == data) }
    }
}

@Test func exportRejectsUnrelatedFilesAndRecognizablePrivateMaterial() throws {
    try exportFolder { root in
        let file = root.appendingPathComponent("Package.swift")
        try Data("let value = 1".utf8).write(to: file)
        let folder = try #require(try SwiftPackageFolder(opening: root))
        #if canImport(Darwin) || canImport(Glibc)
        try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("linked.swift"))
        #expect(throws: ProjectExportError.self) { try ProjectExport.sourceZIP(folder) }
        #endif
        for value in ["let token = \"example-placeholder\"", "/Users/example/Source", "-----BEGIN PRIVATE KEY-----",
                      "let apiToken: String = \"example-placeholder\"", "https://example-placeholder@example.invalid",
                      "https://example.invalid/path?access_token=example-placeholder"] {
            #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["Example.swift": Data(value.utf8)]) }
        }
        _ = try ProjectExport.zip(["Token.swift": Data("struct Token {}".utf8)])
        let path = Data(#".package(path: "/mnt/computer/project")"#.utf8)
        #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["Package.swift": path]) }
        #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["saved.bookmark": Data()]) }
        _ = try ProjectExport.zip(["renderer.js": Data(#"secure ? "password" : "text""#.utf8)])
        let secret = Data(#"{"password":"example-placeholder"}"#.utf8)
        #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["config.json": secret]) }
        var runtime = Data([0, 97, 115, 109]) + Data("/private/var/automount/\0".utf8)
        _ = try ProjectExport.zip(["app.wasm": runtime])
        runtime.append(contentsOf: "/private/var/log/example".utf8)
        #expect(throws: ProjectExportError.self) { try ProjectExport.zip(["app.wasm": runtime]) }
    }
}

@Test func exportStereoWaveHasInterleavedLittleEndianPCM() throws {
    let data = try ProjectExport.wave(stereo: [-1, 0, 1, -32768], sampleRate: 24_000)
    #expect(data.count == 52 && data.exportSize(4) == 44)
    #expect(String(decoding: data[8..<16], as: UTF8.self) == "WAVEfmt ")
    #expect(data.exportWord(20) == 1 && data.exportWord(22) == 2)
    #expect(data.exportSize(24) == 24_000 && data.exportSize(28) == 96_000)
    #expect(data.exportWord(32) == 4 && data.exportWord(34) == 16 && data.exportSize(40) == 8)
    #expect(data.suffix(8) == Data([255, 255, 0, 0, 1, 0, 0, 128]))
    #expect(throws: ProjectExportError.self) { try ProjectExport.wave(stereo: [1], sampleRate: 24_000) }
}

@Test func exportCapturesOnlyTheSelectedExecutableAndItsCurrentSource() throws {
    try exportFolder { root in
        let manifest = """
        import PackageDescription
        let package = Package(
            name: "Examples",
            products: [
                .executable(name: "One", targets: ["First"]),
                .executable(name: "Two", targets: ["Second"])
            ],
            targets: [.executableTarget(name: "First"), .executableTarget(name: "Second")]
        )
        """
        let file = root.appendingPathComponent("Package.swift")
        try Data(manifest.utf8).write(to: file)
        for target in ["First", "Second"] {
            let folder = root.appendingPathComponent("Sources/" + target)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("struct \(target) {}".utf8).write(to: folder.appendingPathComponent("App.swift"))
        }
        let package = try #require(try SwiftPackageFolder(opening: root))
        let first = try package.open("Sources/First/App.swift")
        func input(_ selected: String) throws -> ProjectExportInput {
            try ProjectExportInput(package: package, project: first, product: selected,
                                   hasUnsavedChanges: true, source: "struct FirstEdited {}")
        }
        let edited = try input("One")
        let second = try input("Two")
        #expect(edited.text == "struct FirstEdited {}")
        #expect(second.text == "struct Second {}")
        #expect(throws: ProjectExportError.self) { try input("") }
        #expect(throws: ProjectExportError.self) { try input("Missing") }
        try edited.validate()
        try Data("struct New {}".utf8).write(to: first.file, options: .atomic)
        #expect(throws: ProjectExportError.self) { try edited.validate() }
        #expect(throws: ProjectExportError.self) { try input("One") }
        try second.validate()
        try Data().write(to: root.appendingPathComponent("Sources/Second/Additional.swift"))
        #expect(throws: ProjectExportError.self) { try second.validate() }
        #expect(throws: ProjectExportError.self) { try input("Two") }
        try Data("#error(\"Must not run\")".utf8).write(to: file)
        #expect(throws: ProjectExportError.self) { try edited.validate() }
    }
}

@Test func exportKeepsSavedCompanionsSeparateAndRechecksTheWholeProduct() throws {
    try exportFolder { root in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Sample", products: [.executable(name: "Postcard", targets: ["Card"])],
                              targets: [.executableTarget(name: "Card"), .target(name: "Unused")])
        """
        let entry = "Sources/Card/App.swift", companion = "Sources/Card/Views/-Greeting.swift"
        let app = """
        import SwiftUI
        private let title = "Dawn"
        @main struct Postcard: App { var body: some Scene { WindowGroup { Greeting() } } }
        #Preview { Text("Alternate") }
        """
        let greeting = """
        import SwiftUI
        private let title = "Day 4"
        struct Greeting: View { var body: some View { Text(title) } }
        #Preview { Greeting() }
        """
        let directory = try ExampleLibrary.create([
            "Package.swift": manifest, entry: app, companion: greeting,
            "Sources/Unused/App.swift": "#error(\"Excluded\")"
        ], at: root.appendingPathComponent("Postcard"))
        var package = try #require(try SwiftPackageFolder(opening: directory))
        let file = try package.open(companion)
        func capture(_ source: String, dirty: Bool = false) throws -> ProjectProgram {
            try ProjectExportInput.savedProduct(package: package, project: file, product: "",
                                                hasUnsavedChanges: dirty, source: source)
        }
        #expect(ProjectExportInput.appFiles(package: package, project: file, product: "Postcard",
                                            hasUnsavedChanges: false) == [entry, companion])
        #expect(ProjectExportInput.entry(package: package, project: file, product: "", hasUnsavedChanges: false) == nil)
        let program = try capture(greeting)
        #expect(program.product == "Postcard")
        #expect(program.sources == [entry: Data(app.utf8), companion: Data(greeting.utf8)])
        let native = try ProjectExportInput.appleApplications(program)
        #expect(native.count == 2 && native.allSatisfy { $0.contains("private let title") && !$0.contains("#Preview") })
        try ProjectExportInput.validateDirectBuild(native)
        try program.validate()
        #expect(throws: ProjectExportError.self) { try capture("New text") }
        #expect(throws: ProjectExportError.self) { try capture(greeting, dirty: true) }
        let main = directory.appendingPathComponent(entry)
        try Data((app + "\n// /Users/example/Source").utf8).write(to: main)
        #expect(throws: ProjectExportError.self) { try capture(greeting) }
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
        try Data(app.utf8).write(to: main)
        let extra = directory.appendingPathComponent("Sources/Card/Extra.swift")
        try Data().write(to: extra)
        #expect(throws: ProjectProgram.Issue.changed) { try capture(greeting) }
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
        try FileManager.default.removeItem(at: extra)
        try program.validate()
        var draft = try package.open(entry)
        draft.draft.append(32)
        try package.storeDraft(draft, at: entry)
        #expect(throws: ProjectProgram.Issue.changed) { try capture(greeting) }
        try Data((manifest + "\n// comment").utf8).write(to: directory.appendingPathComponent("Package.swift"))
        #expect(throws: ProjectProgram.Issue.changed) { try program.validate() }
    }
}

@Test func newProjectExportsHelpersWhileShakerSceneIsUnused() throws {
    try exportFolder { root in
        let directory = try StarterApp.create(named: "Greeting", in: root)
        let initial = try #require(try SwiftPackageFolder(opening: directory))
        let entry = try initial.open(StarterApp.appEntry)
        let edited = "import ShakerScene\n" + String(decoding: entry.original, as: UTF8.self)
        do {
            _ = try ProjectExportInput(package: initial, project: entry, product: "",
                                       hasUnsavedChanges: true, source: edited)
            Issue.record("The current editor source imports a package product.")
        } catch ProjectExportError.requiresShakerScene {}

        let first = "Sources/MyApp/A/Title.swift", second = "Sources/MyApp/B/Title.swift"
        for path in [first, second] {
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let helper = "// ShakerScene is unused\nprivate let title = \"ShakerScene\""
            try Data(helper.utf8).write(to: file)
        }
        let package = try #require(try SwiftPackageFolder(opening: directory))
        func capture() throws -> ProjectProgram {
            try ProjectExportInput.savedProduct(package: package, project: nil, product: "",
                                                hasUnsavedChanges: false, source: "")
        }
        let program = try capture()
        #expect(program.sources.keys.sorted() == [first, second, StarterApp.appEntry].sorted())
        let sources = try ProjectExportInput.appleApplications(program)
        #expect(sources.filter { $0.contains("private let title") }.count == 2)
        try ProjectExportInput.validateDirectBuild(sources)
        let blocked = "private let folder = \"/Users/example/Source\""
        try Data(blocked.utf8).write(to: directory.appendingPathComponent(second))
        do {
            _ = try capture()
            Issue.record("Saved product accepted a private companion.")
        } catch ProjectExportError.privateMaterial(let path) {
            #expect(path == second)
        }
        var inputs = try ProjectExportInput.appleInputs(program)
        let slot = try #require(inputs.firstIndex { $0.path == second })
        inputs[slot].source = blocked
        do {
            try ProjectExportInput.validateDirectBuild(inputs: inputs)
            Issue.record("Direct build accepted a private companion.")
        } catch ProjectExportError.privateMaterial(let path) {
            #expect(path == second)
        }
        for fragment in ["import /* dependency */ ShakerScene", "#if canImport(ShakerScene)\n#endif"] {
            try Data(fragment.utf8).write(to: directory.appendingPathComponent(second))
            do {
                _ = try capture()
                Issue.record("A dependency in a companion source would be dropped.")
            } catch ProjectExportError.requiresShakerScene {}
        }
    }
}

@Test func exportAllowsOnlyTheTemplateDependencyRegardlessOfExecutableName() throws {
    try exportFolder { root in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Cards", dependencies: [
            .package(url: "\(BundledShaker.shakerURL)", exact: "\(BundledShaker.shakerVersion)")
        ], targets: [
            .executableTarget(name: "Postcard", dependencies: [.product(name: "ShakerScene", package: "shaker")])
        ])
        """
        let paths = ["Sources/Postcard/App.swift", "Sources/Postcard/Message.swift"]
        let directory = try ExampleLibrary.create([
            "Package.swift": manifest, paths[0]: "import SwiftUI\n@main struct Card: App {}", paths[1]: ""
        ], at: root.appendingPathComponent("Cards"))
        func candidates(_ text: String) throws -> [String] {
            try Data(text.utf8).write(to: directory.appendingPathComponent("Package.swift"))
            let package = try #require(try SwiftPackageFolder(opening: directory))
            return ProjectExportInput.appFiles(package: package, project: nil, product: "Postcard", hasUnsavedChanges: false)
        }
        #expect(try candidates(manifest) == paths)
        #expect(try candidates(manifest.replacingOccurrences(of: "ShakerScene", with: "ShakerWorld")).isEmpty)
        #expect(try candidates(manifest.replacingOccurrences(of: "exact:", with: "from:")).isEmpty)
        let resource = manifest.replacingOccurrences(of: #""shaker")])"#,
                                                      with: #""shaker")], resources: [.copy("card.json")])"#)
        #expect(try candidates(resource).isEmpty)
    }
}

@Test func compilerLocationsUseTheOriginalPathExactlyOnce() {
    let paths = [
        "ShakerInput0.swift": "Sources/Card/First/ShakerInput1.swift",
        "ShakerInput1.swift": "Sources/Card/Second/ShakerInput1.swift",
        "/staging/App.swift": "Sources/Card/Entry.swift"
    ]
    let log = """
    Build failed.
    ShakerInput0.swift:2:3: error: "ShakerInput1.swift"
    2 | print("ShakerInput0.swift")
    ShakerInput1.swift:8:7: note: second file
    /staging/App.swift:11:5: note: entry
    /system/App.swift:13:1: note: unrelated

    """
    #expect(ProjectExportInput.diagnostics(log, paths: paths) == """
    Build failed.
    Sources/Card/First/ShakerInput1.swift:2:3: error: "ShakerInput1.swift"
    2 | print("ShakerInput0.swift")
    Sources/Card/Second/ShakerInput1.swift:8:7: note: second file
    Sources/Card/Entry.swift:11:5: note: entry
    /system/App.swift:13:1: note: unrelated

    """)
}

@Test func directAppleExportAppliesTheSameRestrictionsAcrossAllFiles() throws {
    let app = "import SwiftUI\n@main struct Card: App {}"
    for source in ["#if false\nimport SlalomGame\n#endif", "#externalMacro()", "import AppKit",
                   "@Unknown var value = 0", String(repeating: " ", count: 1_048_576 - app.utf8.count + 1)] {
        #expect(throws: ProjectExportError.self) { try ProjectExportInput.validateDirectBuild([app, source]) }
    }
}

@Test func singleFileExportRefusesResourcesOnlyForProductsThatNeedThem() throws {
    try exportFolder { root in
        let manifest = """
        import PackageDescription
        let package = Package(name: "Samples", targets: [
            .executableTarget(name: "Direct", resources: [.copy("theme.json")]),
            .executableTarget(name: "Linked", dependencies: ["Assets"]),
            .target(name: "Assets", resources: [.process("theme.json")]),
            .executableTarget(name: "Plain")
        ])
        """
        let files = [
            "Package.swift": manifest,
            "Sources/Direct/main.swift": "print(1)", "Sources/Direct/theme.json": "{}",
            "Sources/Linked/main.swift": "print(2)", "Sources/Assets/theme.json": "{}",
            "Sources/Plain/main.swift": "print(3)"
        ].mapValues { Data($0.utf8) }
        for (name, bytes) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        }
        let package = try #require(try SwiftPackageFolder(opening: root))
        func entry(_ product: String) -> String? {
            ProjectExportInput.entry(package: package, project: nil, product: product, hasUnsavedChanges: false)
        }
        #expect(entry("Direct") == nil)
        #expect(entry("Linked") == nil)
        #expect(entry("Plain") == "Sources/Plain/main.swift")
        #expect(try entries(ProjectExport.sourceZIP(package)) == files)
        for name in ["Direct", "Linked"] {
            try Data().write(to: root.appendingPathComponent("Sources/\(name)/Other.swift"))
            #expect(try ProjectExportInput.appFiles(package: package.refreshed(), project: nil, product: name,
                                                    hasUnsavedChanges: false).isEmpty)
        }
    }
}

@Test func exportApplePreflightAcceptsCounterAndRejectsExtensionsToTheCompiler() throws {
    try exportFolder { root in
        let swift = """
        import SwiftUI
        import Isomer
        import Observation
        @main struct MyApp: App {
            @State private var count = 0
            var body: some Scene { WindowGroup { Button("Count") { count += 1 } } }
        }
        """
        let url = root.appendingPathComponent("App.swift")
        try Data(swift.utf8).write(to: url)
        let project = try ProjectFile(opening: url)
        let input = try ProjectExportInput(package: nil, project: project, product: "",
                                           hasUnsavedChanges: false, source: swift)
        #expect(input.text == swift)
        #expect(try input.webSource() == swift)
        let directive = try ProjectExportInput(package: nil, project: project, product: "",
                                               hasUnsavedChanges: true, source: swift + "\nlet path = #filePath")
        #expect(throws: ProjectExportError.self) { try directive.webSource() }
        #expect(!input.appleSource.contains("import Isomer"))
        try ProjectExportInput.validateDirectBuild(input.appleSource)
        for fragment in ["import Another", "import/*comment*/Another", "import SwiftUI; import Another",
                         "@Observable class M {}", "#Preview {}", "#filePath", "#sourceLocation()",
                         "#externalMacro(module: \"Foo\", type: \"M\")", "macro Example()"] {
            #expect(throws: ProjectExportError.self) {
                try ProjectExportInput.validateDirectBuild(input.appleSource + "\n" + fragment)
            }
        }
        try Data("let value = 3".utf8).write(to: url, options: .atomic)
        #expect(throws: ProjectExportError.self) { try input.validate() }
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        let manifest = try ProjectFile(opening: root.appendingPathComponent("Package.swift"))
        #expect(throws: ProjectExportError.self) {
            try ProjectExportInput(package: nil, project: manifest, product: "",
                                   hasUnsavedChanges: true, source: swift)
        }
    }
}

@Test func exportNeedsFreshConsentIfTheDestinationChangesWhileBuilding() throws {
    try exportFolder { root in
        let output = root.appendingPathComponent("Output.zip")
        let first = Data("first".utf8), newer = Data("newer file".utf8)
        let empty = try ProjectExportDestination(approvedBySavePanel: output)
        try first.write(to: output)
        #expect(throws: ProjectExportError.self) { try empty.write(newer) }
        #expect(try Data(contentsOf: output) == first)
        let existing = try ProjectExportDestination(approvedBySavePanel: output)
        try newer.write(to: output, options: .atomic)
        #expect(throws: ProjectExportError.self) { try existing.write(first) }
        #expect(try Data(contentsOf: output) == newer)
        let approved = try ProjectExportDestination(approvedBySavePanel: output)
        try approved.write(first)
        #expect(try Data(contentsOf: output) == first)
        let link = root.appendingPathComponent("Alias.zip")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: output)
        #expect(throws: ProjectExportError.self) { try ProjectExportDestination(approvedBySavePanel: link) }
        let fresh = root.appendingPathComponent("New.zip")
        try ProjectExportDestination(approvedBySavePanel: fresh).write(newer)
        #expect(try Data(contentsOf: fresh) == newer)
    }
}

@Test func exportBuildsTheAppAndPreservesAuthoredPreviewsInEditableCopies() throws {
    try exportFolder { root in
        let starter = try StarterApp.create(named: "My Greeting", in: root)
        let package = try #require(try SwiftPackageFolder(opening: starter))
        let entry = try package.open(StarterApp.appEntry)
        let text = String(decoding: entry.original, as: UTF8.self)
        let input = try ProjectExportInput(package: package, project: entry, product: "MyApp",
                                           hasUnsavedChanges: false, source: text)
        let normal = try ProjectPreview.application(text)
        #expect(normal.contains("@main") && !normal.contains("#Preview"))
        #expect(try input.webSource() == normal)
        #expect(try input.appleApplication() == normal)
        try ProjectExportInput.validateDirectBuild(input.appleApplication())
        #expect(try ProjectPreview.previews(text).count == 1)
        for platform in ["macos", "ios"] {
            let project = try ProjectNative.apple(source: input.appleSource, name: "Greeting", platform: platform)
            #expect(try entries(ProjectExport.zip(project))["App/App.swift"] == entry.original)
        }

        let edited = text + "\n#Preview(\"Only in Xcode\") { Text(\"Evening\") }\n"
        let draft = try ProjectExportInput(package: package, project: entry, product: "MyApp",
                                          hasUnsavedChanges: true, source: edited)
        #expect(draft.appleSource.contains("Evening"))
        #expect(try !draft.webSource().contains("Evening"))
        #expect(try !draft.appleApplication().contains("Evening"))
        let invalid = try ProjectExportInput(package: package, project: entry, product: "MyApp",
                                            hasUnsavedChanges: true, source: text + "\n#Preview {")
        #expect(throws: (any Error).self) { try invalid.webSource() }
        #expect(throws: (any Error).self) { try invalid.appleApplication() }
        #expect(invalid.appleSource.hasSuffix("#Preview {"))
    }
}

@Test func sourceZIPPreservesTheRemoteShakerPinAndRestoresAUsablePackage() throws {
    try exportFolder { root in
        let original = try StarterApp.create(named: "Postcard", in: root)
        let package = try #require(try SwiftPackageFolder(opening: original))
        let snapshot = try entries(ProjectExport.sourceZIP(package))
        let manifest = try #require(snapshot["Package.swift"])
        let app = try #require(snapshot[StarterApp.appEntry])
        #expect(snapshot.count == 2)
        #expect(String(decoding: manifest, as: UTF8.self).contains(BundledShaker.shakerURL))
        #expect(String(decoding: manifest, as: UTF8.self).contains("exact: \"\(BundledShaker.shakerVersion)\""))
        #expect(String(decoding: app, as: UTF8.self).contains("#Preview"))
        #expect(try package.open("Package.swift").original == manifest)
        #expect(try package.open(StarterApp.appEntry).original == app)

        let extracted = root.appendingPathComponent("Extracted")
        for (path, bytes) in snapshot {
            let file = extracted.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        }
        let opened = try #require(try SwiftPackageFolder(opening: extracted))
        let summary = try #require(opened.summary)
        #expect(BundledShaker.usesBundledShaker(summary))
        let program = try ProjectProgram(package: opened, product: "MyApp", file: nil)
        #expect(program.sources == [StarterApp.appEntry: app])
        try program.validate()
        #expect(try ProjectExport.sourceZIP(opened) == ProjectExport.sourceZIP(package))
    }
}
