#if os(macOS) || os(Linux)
import Foundation
import ShakerWorkspace
import Testing

private let nativeManifest = """
// This input manifest must never be run or copied.
import PackageDescription
let package = Package(
    name: "Unrelated title",
    products: [
        .executable(name: "Talk", targets: ["Console"]),
        .library(name: "Library", targets: ["Words"]),
    ],
    targets: [
        .executableTarget(name: "Console", dependencies: ["Words"],
                          path: "Tool", exclude: ["Other.swift"],
                          resources: [.copy("Samples"), .process("Greeting.txt")]),
        .target(name: "Words"),
        .executableTarget(name: "Unrelated"),
    ]
)
"""

private func nativeProject(_ main: String = "print(1)") throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    return try ProjectBundle.create(at: root, files: [
        "Package.swift": Data(nativeManifest.utf8),
        "Tool/main.swift": Data(main.utf8),
        "Tool/Other.swift": Data("excluded".utf8),
        "Tool/Samples/Test.txt": Data("test".utf8),
        "Tool/Greeting.txt": Data("hello".utf8),
        "Sources/Words/Words.swift": Data("public let greeting = \"hello\"".utf8),
        "Sources/Unrelated/main.swift": Data("unrelated".utf8),
    ])
}

@Test func nativeReviewContainsOnlySelectedTargetsAndTheGeneratedManifest() throws {
    let fm = FileManager.default
    let root = try nativeProject()
    defer { try? fm.removeItem(at: root) }
    try Data("unused manifest".utf8).write(to: root.appendingPathComponent("Package@swift-6.2.swift"))
    try fm.createDirectory(at: root.appendingPathComponent(".swiftpm"), withIntermediateDirectories: false)
    let package = try #require(try SwiftPackageFolder(opening: root))
    let plan = try NativeProductPlan(package: package, product: "Talk")
    #expect(!plan.buildOnly)
    #expect(plan.dependencies.isEmpty)
    #expect(plan.files.keys.sorted() == ["Package.swift", "Sources/Words/Words.swift", "Tool/Greeting.txt",
                                         "Tool/Samples/Test.txt", "Tool/main.swift"])
    let manifest = String(decoding: try #require(plan.files["Package.swift"]), as: UTF8.self)
    #expect(!manifest.contains("Unrelated"))
    #expect(!manifest.contains("Other.swift"))
    #expect(!manifest.contains("input manifest"))
    #expect(manifest.contains(".copy(\"Samples\")"))
    #expect(manifest.contains(".process(\"Greeting.txt\")"))
    let library = try NativeProductPlan(package: package, product: "Library")
    #expect(library.buildOnly)
    #expect(library.files.keys.sorted() == ["Package.swift", "Sources/Words/Words.swift"])
    #expect(try NativeProductPlan(package: package, product: "Talk", buildOnly: true).buildOnly)
    #expect(throws: NativeProductPlan.Issue.self) { try NativeProductPlan(package: package, product: "Absent") }

    let source = root.appendingPathComponent("Tool/main.swift")
    try Data("print(2)".utf8).write(to: source)
    #expect(plan.files["Tool/main.swift"] == Data("print(1)".utf8))
    try fm.linkItem(at: source, to: root.appendingPathComponent("extra"))
    #expect(throws: ProjectExportError.self) { try NativeProductPlan(package: package, product: "Talk") }
    try fm.removeItem(at: source)
    try fm.createSymbolicLink(at: source, withDestinationURL: root.appendingPathComponent("extra"))
    #expect(throws: NativeProductPlan.Issue.self) { try NativeProductPlan(package: package, product: "Talk") }
}

@Test func nativeReviewShowsPendingEditsAcrossThePackageWithoutApprovingThem() throws {
    let root = try nativeProject()
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try #require(try SwiftPackageFolder(opening: root))
    let plan = try NativeProductPlan(package: package, product: "Talk")
    let paths = ["Package.swift", "Sources/Unrelated/main.swift", "Sources/Words/Words.swift",
                 "Tool/Greeting.txt", "Tool/Other.swift"]
    let marks = paths.map { package.root.appendingPathComponent($0).path }
    let other = package.root.path + "-other/Tool/main.swift"
    let pending = PreviewReview(paths: marks + [other])
    #expect(plan.pendingFiles(in: pending) == paths)
    #expect(plan.pendingFiles(in: PreviewReview()).isEmpty)
    #expect(pending.paths == (marks + [other]).sorted())
    #expect(plan.reviewPage(for: "Tool/Other.swift") == nil)
    #expect(plan.reviewPage(for: "Sources/Unrelated/main.swift") == nil)
    #expect(plan.reviewPage(for: "../Tool/main.swift") == nil)
}

@Test func nativeReviewOpensOnlySnapshotBytesIncludingGeneratedManifestAndBinaryResources() throws {
    let source = String(repeating: "a", count: 8_191) + "🎨\nprint(1)"
    let root = try nativeProject(source)
    defer { try? FileManager.default.removeItem(at: root) }
    let binary = "Tool/Samples/Test.txt"
    try Data([0, 0xFF, 0xAB, 1]).write(to: root.appendingPathComponent(binary))
    let package = try #require(try SwiftPackageFolder(opening: root))
    let plan = try NativeProductPlan(package: package, product: "Talk")
    // The review must remain usable even if the checkout disappears.
    try FileManager.default.removeItem(at: root)
    let hex = try #require(plan.reviewPage(for: binary))
    #expect(hex.isHex && hex.text == "00 FF AB 01")
    #expect(plan.reviewPage(for: "Tool/main.swift")?.pageCount == 2)
    for (path, data) in plan.files where path != binary {
        let first = try #require(plan.reviewPage(for: path))
        var shown = ""
        for index in 0..<first.pageCount {
            let page = try #require(plan.reviewPage(for: path, page: index))
            #expect(!page.isHex)
            shown += page.text
        }
        #expect(Data(shown.utf8) == data)
        #expect(plan.reviewPage(for: path, page: first.pageCount) == nil)
        #expect(plan.reviewPage(for: path, page: .max) == nil)
        #expect(plan.reviewPage(for: path, page: -1) == nil)
    }
}

@Test func nativeReviewChecksOnlyExactUnaliasedReleasesAndRetainsNoBuildConfiguration() throws {
    let fm = FileManager.default
    let root = try nativeProject()
    defer { try? fm.removeItem(at: root) }
    let url = "https://github.com/AttilaTheFun/shaker.git"
    let manifest = root.appendingPathComponent("Package.swift")
    func load(_ dependency: String) throws -> SwiftPackageFolder {
        let text = """
        import PackageDescription
        let package = Package(name: "Test", dependencies: [.package(\(dependency))], targets: [
            .executableTarget(name: "App", dependencies: [.product(name: "ShakerScene", package: "shaker")],
                              path: "Tool")
        ])
        """
        try Data(text.utf8).write(to: manifest)
        return try #require(try SwiftPackageFolder(opening: root))
    }
    let original = try load("url: \"\(url)\", exact: \"0.74.1\"")
    let approved = try NativeProductPlan(package: original, product: "App")
    #expect(approved.dependencies == ["\(url)  0.74.1"])
    #expect(!String(decoding: try JSONEncoder().encode(original.summary), as: UTF8.self).contains(url))
    for rule in ["path: \"../shaker\"", "url: \"\(url)\", from: \"0.74.1\"",
                 "url: \"\(url)\", branch: \"main\"", "url: \"\(url)\", revision: \"abcd\"",
                 "name: \"shaker\", url: \"\(url)\", exact: \"0.74.1\"",
                 "url: \"\(url)\", exact: \"main\""] {
        let folder = try load(rule)
        #expect(throws: NativeProductPlan.Issue.self) { try NativeProductPlan(package: folder, product: "App") }
    }
    #expect(throws: NativeProductPlan.Issue.self) { try NativeProductPlan(package: original, product: "App") }
    try Data((nativeManifest + "\nprint(1)").utf8).write(to: manifest)
    let dynamic = try #require(try SwiftPackageFolder(opening: root))
    #expect(throws: NativeProductPlan.Issue.self) { try NativeProductPlan(package: dynamic, product: "Talk") }
}

private actor TerminalLog {
    var text = ""
    var started = false
    func append(_ bytes: Data) { text += String(decoding: bytes, as: UTF8.self) }
    func begin() { started = true }
}

@Test func nativeTemplateOnlyExcludesDirectoriesInTheSelectedProduct() throws {
    let root = try ProjectTemplate.toolkit.create(at: FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString + ".shaker", isDirectory: true))
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try #require(try SwiftPackageFolder(opening: root))
    let review = try NativeProductPlan(package: folder, product: "MyCLI")
    let manifest = String(decoding: try #require(review.files["Package.swift"]), as: UTF8.self)
    #expect(manifest.contains(#"exclude: ["Sources/MyCLI"]"#))
    #expect(!manifest.contains("Sources/MyApp"))
    #expect(!manifest.contains("Editor.swift"))
    #expect(!manifest.contains("Tests"))
    #expect(review.files["Resources/ProjectLibrary/Message.txt"] == Data("Hello".utf8))
}

@Test func nativeApplicationLaunchRequiresASwiftUIEntryInTheSelectedProduct() throws {
    let root = try ProjectTemplate.toolkit.create(at: FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString + ".shaker", isDirectory: true))
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try #require(try SwiftPackageFolder(opening: root))
    let app = try NativeProductPlan(package: folder, product: "MyApp")
    #expect(app.launchesSwiftUIApp)
    #expect(app.files["Resources/ProjectLibrary/Message.txt"] == Data("Hello".utf8))
    #expect(try !NativeProductPlan(package: folder, product: "MyApp", buildOnly: true).launchesSwiftUIApp)
    #expect(try !NativeProductPlan(package: folder, product: "MyCLI").launchesSwiftUIApp)
    #expect(try !NativeProductPlan(package: folder, product: "ProjectLibrary").launchesSwiftUIApp)

    let command = try nativeProject("""
    import SwiftUI
    // @main struct Example: App {}
    @main struct Tool { static func main() { print("text") } }
    """)
    defer { try? FileManager.default.removeItem(at: command) }
    let ui = Data("import SwiftUI\n@main struct Example: App {}".utf8)
    try ui.write(to: command.appendingPathComponent("Tool/Other.swift"))
    try ui.write(to: command.appendingPathComponent("Sources/Words/Words.swift"))
    let package = try #require(try SwiftPackageFolder(opening: command))
    #expect(try !NativeProductPlan(package: package, product: "Talk").launchesSwiftUIApp)
}

@Test func nativeStopBeforeLaunchCannotStartAnyProcess() async throws {
    let root = try nativeProject()
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try #require(try SwiftPackageFolder(opening: root))
    let run = NativeProductExecution(approved: try NativeProductPlan(package: package, product: "Talk"))
    run.stop()
    run.stop()
    #expect(throws: NativeProductPlan.Issue.self) { try run.send("unused") }
    await #expect(throws: NativeProductPlan.Issue.self) {
        try await run.run { _ in Issue.record("A stopped run emitted an event") }
    }
}

@Suite(.serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/swift"),
                            "Native runs use the installed system Swift toolchain."), .timeLimit(.minutes(1)))
struct NativeProductTerminalTests {
    #if os(macOS)
    @Test func nativeAppReceivesAnIsolatedBundleAndLibraryResources() async throws {
        let root = try ProjectTemplate.toolkit.create(at: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".shaker", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: root) }
        // Override the default App entry so this test doesn't need a display.
        let probe = """
        import Foundation
        import SwiftUI
        import ProjectLibrary
        @main struct Probe: App {
            var body: some Scene { WindowGroup { EmptyView() } }
            static func main() {
                print("bundle", Bundle.main.bundleIdentifier ?? "missing")
                print("resource", Greeting.message)
            }
        }
        """
        try Data(probe.utf8).write(to: root.appendingPathComponent("Sources/MyApp/App.swift"))
        let package = try #require(try SwiftPackageFolder(opening: root))
        let plan = try NativeProductPlan(package: package, product: "MyApp")
        let run = NativeProductExecution(approved: plan)
        let log = TerminalLog()
        let result = try await run.run { event in
            if case .running = event { await log.begin() }
            if case .output(let bytes) = event, await log.started { await log.append(bytes) }
        }
        let text = await log.text
        #expect(result == 0)
        #expect(text.contains("bundle app.shaker.run."))
        #expect(text.contains("resource Hello"))
        #expect(run.applicationProcessIdentifier == nil)
    }
    #endif

    @Test func nativeTerminalBuildsSavedBytesAndReadsBothStreams() async throws {
        let root = try nativeProject("""
        import Foundation
        import Words
        let input = readLine() ?? "no input"
        FileHandle.standardError.write(Data("diagnostic".utf8))
        print(greeting + " " + input.uppercased())
        print("isolated", ProcessInfo.processInfo.environment["GIT_CONFIG_GLOBAL"] == "/dev/null")
        exit(13)
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try #require(try SwiftPackageFolder(opening: root))
        let plan = try NativeProductPlan(package: package, product: "Talk")
        let run = NativeProductExecution(approved: plan)
        try Data("print(0)".utf8).write(to: root.appendingPathComponent("Tool/main.swift"))
        let log = TerminalLog()
        let result = try await run.run { event in
            switch event {
            case .building: break
            case .running:
                await log.begin()
                do { try run.send("terminal\n") } catch { run.stop() }
            case .output(let bytes): await log.append(bytes)
            }
        }
        let text = await log.text
        #expect(result == 13)
        #expect(await log.started)
        #expect(text.contains("hello TERMINAL"))
        #expect(text.contains("diagnostic"))
        #expect(text.contains("isolated true"))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".build").path))
        await #expect(throws: NativeProductPlan.Issue.self) { try await run.run { _ in } }
    }

    @Test func nativeStopInterruptsWaitingProgramAndRemovesTemporaryBuild() async throws {
        let root = try nativeProject("""
        import Foundation
        print("workspace=" + FileManager.default.currentDirectoryPath)
        _ = readLine()
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try #require(try SwiftPackageFolder(opening: root))
        let run = NativeProductExecution(approved: try NativeProductPlan(package: package, product: "Talk"))
        let log = TerminalLog()
        await #expect(throws: NativeProductPlan.Issue.self) {
            try await run.run { event in
                if case .running = event { await log.begin() }
                if case .output(let bytes) = event, await log.started {
                    await log.append(bytes)
                    if await log.text.contains(where: \.isNewline) { run.stop() }
                }
            }
        }
        let text = await log.text
        let line = try #require(text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("workspace=") })
        let checkout = String(line.dropFirst("workspace=".count))
        #expect(checkout.hasSuffix("/source"))
        #expect(!FileManager.default.fileExists(atPath: checkout))
        #expect(throws: NativeProductPlan.Issue.self) { try run.send("finishing\n") }
    }

    @Test func nativeLibraryBuildNeverStartsAProgram() async throws {
        let root = try nativeProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try #require(try SwiftPackageFolder(opening: root))
        let run = NativeProductExecution(approved: try NativeProductPlan(package: package, product: "Library"))
        let exit = try await run.run { event in
            if case .running = event { Issue.record("A library ran as an executable") }
        }
        #expect(exit == 0)
    }
}
#endif
