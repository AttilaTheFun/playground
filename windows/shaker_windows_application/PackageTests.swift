import Foundation
import ShakerWorkspace
import Testing

@Test func incompleteCompilerIdentifiesTheNeededPartWithoutStartingAnyProcess() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("Windows app \(UUID().uuidString)")
    defer { try? files.removeItem(at: root) }
    let missing = try #require(WindowsToolchain.problem(in: root, for: .command))
    #expect(missing.contains("swift-frontend.exe"))
    #expect(missing.contains("SwiftPM"))
    #expect(WindowsToolchain.capabilities(in: root).contains("still edit"))
    func stage(_ product: WindowsToolchain.Product) throws {
        for item in WindowsToolchain.requiredFiles(for: product) {
            let file = root.appendingPathComponent(item)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Fixture".utf8).write(to: file)
        }
    }
    try stage(.library)
    #expect(WindowsToolchain.capabilities(in: root).contains("Library builds"))
    #expect(WindowsToolchain.problem(in: root, for: .library) == nil)
    #expect(WindowsToolchain.problem(in: root, for: .command)?.contains("wasm-ld.exe") == true)
    try stage(.command)
    #expect(WindowsToolchain.capabilities(in: root).contains("run commands"))
    #expect(WindowsToolchain.problem(in: root, for: .command) == nil)
    #expect(WindowsToolchain.problem(in: root, for: .application)?.contains("SwiftUI.swiftmodule") == true)
    try stage(.application)
    #expect(WindowsToolchain.capabilities(in: root).contains("run apps"))
    #expect(WindowsToolchain.problem(in: root, for: .application) == nil)
    let loader = root.appendingPathComponent("shaker_wasm_loader.exe")
    try Data().write(to: loader)
    #expect(WindowsToolchain.problem(in: root, for: .application)?.contains("shaker_wasm_loader.exe") == true)
    try files.removeItem(at: loader)
    #expect(WindowsToolchain.problem(in: root, for: .application)?.contains("shaker_wasm_loader.exe") == true)
    #expect(WindowsToolchain.problem(in: root, for: .command) == nil)
}

@Test func editsStudioSourceAndReopensProjectsInPrivateProfile() throws {
    let files = FileManager.default
    let profile = files.temporaryDirectory.appendingPathComponent("Profile \(UUID().uuidString)")
    let root = profile.appendingPathComponent("shaker")
    defer { try? files.removeItem(at: profile) }

    let examples = try #require(try ProjectBundle.installOnce(in: root) {
        let path = "shared/app/Examples.zip"
        if let manifest = ProcessInfo.processInfo.environment["RUNFILES_MANIFEST_FILE"] {
            let list = try String(contentsOfFile: manifest, encoding: .utf8)
            let key = "_main/\(path) "
            if let line = list.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(key) }) {
                return try Data(contentsOf: URL(fileURLWithPath: String(line.dropFirst(key.count))))
            }
        }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    })
    let folder = try #require(try SwiftPackageFolder(opening: examples, includingResources: true))
    try PackageChecks.plans(folder)
    let saved = try PackageChecks.save(folder)

    var library = LocalPackages(root: root)
    let project = try library.create(named: "Swatches", from: .toolkit)
    let toolkit = try #require(try SwiftPackageFolder(opening: project, includingResources: true))
    try PackageChecks.toolkit(toolkit)
    #expect(throws: (any Error).self) { try library.create(named: "Swatches", from: .app) }
    var reloaded = LocalPackages(root: root)
    reloaded.refresh()
    #expect(reloaded.projects == [project])
    let previous = try ProjectBundle.installOnce(in: root) {
        Issue.record("A packaged update must preserve the saved user source")
        return Data()
    }
    #expect(previous == examples)
    #expect(try folder.open(saved.path).original == saved.data)
}

#if os(Linux)
/// Force an exit before a run cover could mount. No GUI, shell, user files
/// or compiler required. The process arguments are ignored by both tools.
@Test @MainActor func desktopLoaderRetainsEarlyFailureAndIgnoresReplacedProcess() async throws {
    let run = DesktopRun()
    defer { run.stop() }
    func launch(_ name: String) throws {
        try run.start(loader: URL(fileURLWithPath: "/usr/bin/\(name)"), reactor: "app.wasm", project: "Test")
    }
    func finish() async throws {
        for _ in 0..<200 where run.state == .running { try await Task.sleep(for: .milliseconds(10)) }
    }
    try launch("false")
    try await finish()
    #expect(run.state == .failed(1))
    run.stop()
    #expect(run.state == .closed)

    try launch("false")
    try launch("true")
    try await finish()
    #expect(run.state == .closed)
    #expect(!run.log.contains("closed (1)"))
    #expect(run.log.contains("closed (0)"))
}
#endif

@Test func stagedPathsMapToProjectFilesWithoutRewritingQuotedMessages() {
    let windows = #"C:\Users\Test User\Shaker App\sources-0\ShakerInput1.swift"#
    let posix = "/tmp/Test Session/sources-1/ShakerInput2.swift"
    let quoted = #"error: "C:\Others\Source File.swift:11:6: note" and /tmp/text/Name.swift"#
    let message = [
        windows + ":7:4: " + quoted,
        posix + ":3:9: note: declared here",
        "3 | print(\"/tmp/example/Name.swift\")",
        "/external/SDK/ShakerInput1.swift:2:9: note: unrelated",
        "C:/Users/Test User/Shaker App/sources-0/ShakerInput1.swift:9:2: error: unknown",
    ].joined(separator: "\r\n")
    let shortened = CompilerDiagnostics.prettify(message, staged: [windows, posix])
    let mapped = ProjectExportInput.diagnostics(shortened, paths: [
        "ShakerInput1.swift": "Sources/Tools/Main Window.swift",
        "ShakerInput2.swift": "Sources/Tools/Model.swift",
    ])
    #expect(mapped == """
    Sources/Tools/Main Window.swift:7:4: \(quoted)
    Sources/Tools/Model.swift:3:9: note: declared here
    3 | print("/tmp/example/Name.swift")
    /external/SDK/ShakerInput1.swift:2:9: note: unrelated
    Sources/Tools/Main Window.swift:9:2: error: unknown
    """)
}
