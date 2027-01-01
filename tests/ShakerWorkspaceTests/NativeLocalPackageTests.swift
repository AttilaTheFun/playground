#if os(macOS) || os(Linux)
import Foundation
import ShakerWorkspace
import Testing

private struct LocalProject {
    let base: URL
    var app: URL { base.appendingPathComponent("App", isDirectory: true) }
    var words: URL { base.appendingPathComponent("Words", isDirectory: true) }
    let files = FileManager.default

    init(path: String = "../Words") throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try write("App/Package.swift", """
            import PackageDescription
            let package = Package(name: "App", dependencies: [
                .package(path: "\(path)"), .package(path: "../Unused")
            ], targets: [
                .executableTarget(name: "App", dependencies: [.product(name: "Vocabulary", package: "Words")]),
                .executableTarget(name: "Other", dependencies: ["Unused"])
            ])
            """)
        try write("App/Sources/App/main.swift", "import Words\nprint(greeting)")
        try write("Words/Package.swift", Self.library)
        try write("Words/Sources/Words/Words.swift", "public let greeting = \"sample\"")
        try write("Words/Sources/Words/Message.txt", "letters")
        try write("Words/Sources/Private/Private.swift", "unused")
    }

    static let library = """
        // Original comment is never passed to SwiftPM.
        import PackageDescription
        let package = Package(name: "Library", products: [
            .library(name: "Vocabulary", targets: ["Words"]),
            .library(name: "Private", targets: ["Private"])
        ], targets: [
            .target(name: "Words", resources: [.copy("Message.txt")]),
            .target(name: "Private")
        ])
        """

    func write(_ path: String, _ text: String) throws {
        let url = base.appendingPathComponent(path)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func plan(_ grants: [PackageDirectory] = []) throws -> NativeProductPlan {
        let folder = try #require(try SwiftPackageFolder(opening: app))
        return try NativeProductPlan(package: folder, product: "App", localPackages: grants)
    }
}

@Test func nativeSnapshotsUseTheMinimumsOfEachPackage() throws {
    let project = try LocalProject()
    defer { try? project.files.removeItem(at: project.base) }
    let manifest = try String(contentsOf: project.app.appendingPathComponent("Package.swift"), encoding: .utf8)
    let grant = try #require(try PackageDirectory(opening: project.words))
    let implicit = try project.plan([grant])
    let root = try #require(implicit.files["Package.swift"])
    #expect(!String(decoding: root, as: UTF8.self).contains("platforms:"))
    try project.write("App/Package.swift", manifest.replacingOccurrences(
        of: "dependencies: [\n", with: "platforms: [.macOS(.v26), .iOS(.v18)], dependencies: [\n"))
    try project.write("Words/Package.swift", LocalProject.library.replacingOccurrences(
        of: "products: [", with: #"platforms: [.macOS("13.2.1"), .visionOS(.v1)], products: ["#))
    let explicit = try project.plan([grant])
    let manifests = explicit.files.filter { $0.key.hasSuffix("Package.swift") }
    #expect(manifests.count == 2)
    for (path, data) in manifests {
        let staged = String(decoding: data, as: UTF8.self)
        let platforms = path == "Package.swift" ? ".macOS(.v26), .iOS(.v18)" : #".macOS("13.2.1"), .visionOS(.v1)"#
        #expect(staged.contains("platforms: [\(platforms)],"))
        #expect(PackageSummary(source: data) != nil)
    }
}

@Test func nativePlatformsOnlyAcceptLiteralVersions() {
    for entry in [".macOS(deployment)", ".macOS(.v14_)", ".macOS(.v14), .macOS(.v10_15)",
                  #".macOS("14.0" + suffix)"#, #".iOS("17.0\(patch)")"#, #".iOS("17..0")"#] {
        let source = """
        import PackageDescription
        let package = Package(name: "Sample", platforms: [\(entry)], targets: [.target(name: "Sample")])
        """
        #expect(PackageSummary(source: Data(source.utf8)) == nil)
    }
}

@Test func nativeSiblingNeedsAnExactLiveGrantAndOnlyNamedProductsAreIncluded() throws {
    let project = try LocalProject()
    defer { try? project.files.removeItem(at: project.base) }
    let app = try #require(try SwiftPackageFolder(opening: project.app))
    let json = String(decoding: try JSONEncoder().encode(app.summary), as: UTF8.self)
    #expect(!json.contains("../Words"))
    let wrong = try #require(try PackageDirectory(opening: project.base))
    for grants in [[], [wrong]] {
        do {
            _ = try project.plan(grants)
            Issue.record("An unselected sibling was accepted")
        } catch NativeProductPlan.Issue.localPackage(let identity, let requested) {
            #expect(requested.path.utf8.elementsEqual(project.words.path.utf8))
            #expect(identity == "Words")
        }
    }
    let grant = try #require(try PackageDirectory(opening: project.words))
    let plan = try project.plan([grant])
    #expect(plan.localPackages == [grant.url])
    #expect(!plan.usesMacros)
    #expect(plan.dependencies.isEmpty)
    #expect(plan.files.count == 5)
    let changed = "Sources/Words/Words.swift"
    let pending = PreviewReview(paths: [project.words.appendingPathComponent(changed).path])
    let staged = try #require(plan.files.keys.first { $0.hasSuffix(changed) })
    #expect(plan.pendingFiles(in: pending) == [staged])
    #expect(plan.reviewPage(for: staged)?.text == "public let greeting = \"sample\"")
    #expect(plan.files.keys.contains { $0.hasSuffix("Sources/Words/Message.txt") })
    #expect(!plan.files.keys.contains { $0.contains("Private") })
    for (path, bytes) in plan.files where path.hasSuffix("Package.swift") {
        let manifest = String(decoding: bytes, as: UTF8.self)
        #expect(!manifest.contains("Original comment"))
        #expect(!manifest.contains("../Words"))
        #expect(!manifest.contains("Unused"))
        #expect(PackageSummary(source: bytes) != nil)
    }
    try project.files.moveItem(at: project.words, to: project.base.appendingPathComponent("Moved"))
    try project.write("Words/Package.swift", LocalProject.library)
    #expect(throws: (any Error).self) { try project.plan([grant]) }
}

@Test func nativeLocalSnapshotsRejectUnindexedAliasesAndNonliteralInputs() throws {
    let project = try LocalProject(path: "Subpackages/Words")
    defer { try? project.files.removeItem(at: project.base) }
    let nested = project.app.appendingPathComponent("Subpackages/Words", isDirectory: true)
    try project.files.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
    try project.files.createSymbolicLink(at: nested, withDestinationURL: project.words)
    #expect(throws: (any Error).self) { try project.plan() }
    try project.files.removeItem(at: nested)
    try project.files.moveItem(at: project.words, to: nested)
    let plan = try project.plan()
    #expect(plan.localPackages == [nested])
    let manifest = nested.appendingPathComponent("Package.swift")
    let staged = try #require(plan.files.keys.first { $0.hasSuffix("/Package.swift") })
    #expect(plan.pendingFiles(in: PreviewReview(paths: [manifest.path])) == [staged])
    let other = project.base.appendingPathComponent("Alias.swift")
    try project.files.linkItem(at: manifest, to: other)
    #expect(throws: ProjectExportError.self) { try project.plan() }
    try project.files.removeItem(at: other)
    try project.write("App/Subpackages/Words/Package.swift", LocalProject.library + "\nfatalError()")
    #expect(throws: NativeProductPlan.Issue.self) { try project.plan() }
    try project.write("App/Subpackages/Words/Package.swift", LocalProject.library)
    let source = nested.appendingPathComponent("Sources/Words/Words.swift")
    try project.files.linkItem(at: source, to: other)
    #expect(throws: ProjectExportError.self) { try project.plan() }
}

@Test func nativeLocalPackageIncludesMacroCodeAndReportsItsReleaseWithoutResolvingIt() throws {
    let project = try LocalProject()
    defer { try? project.files.removeItem(at: project.base) }
    try project.write("Words/Package.swift", """
        import CompilerPluginSupport
        import PackageDescription
        let package = Package(name: "Words",
            products: [.library(name: "Vocabulary", targets: ["Words"])],
            dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")],
            targets: [
                .target(name: "Words", dependencies: ["WordMacros"]),
                .macro(name: "WordMacros", dependencies: [
                    .product(name: "SwiftSyntax", package: "swift-syntax")
                ])
            ])
        """)
    try project.write("Words/Sources/WordMacros/Macro.swift", "#error(\"never run this\")")
    let grant = try #require(try PackageDirectory(opening: project.words))
    let review = try project.plan([grant])
    #expect(review.usesMacros)
    #expect(review.dependencies == ["https://github.com/swiftlang/swift-syntax.git  604.0.0"])
    #expect(review.files.keys.contains { $0.hasSuffix("/WordMacros/Macro.swift") })
    let generated = try #require(review.files.first { $0.key.hasSuffix("/Package.swift") })
    let text = String(decoding: generated.value, as: UTF8.self)
    #expect(text.contains("import CompilerPluginSupport"))
    #expect(text.contains(".macro(name: \"WordMacros\""))
}

@Test func nativeLocalPackageRejectsCyclesAndUnboundedGraphs() throws {
    let project = try LocalProject(path: "Modules/Words")
    defer { try? project.files.removeItem(at: project.base) }
    func link(_ name: String, to next: String) throws {
        try project.write("App/Modules/\(name)/Package.swift", """
            import PackageDescription
            let package = Package(name: "\(name)",
                products: [.library(name: "Vocabulary", targets: ["\(name)"])],
                dependencies: [.package(path: "../\(next)")],
                targets: [.target(name: "\(name)", dependencies: [
                    .product(name: "Vocabulary", package: "\(next)")
                ])])
            """)
        try project.write("App/Modules/\(name)/Sources/\(name)/Value.swift", "let value = 0")
    }
    try link("Words", to: "Two")
    try link("Two", to: "Words")
    #expect(throws: NativeProductPlan.Issue.self) { try project.plan() }
    try link("Words", to: "Step1")
    for index in 1...32 { try link("Step\(index)", to: "Step\(index + 1)") }
    #expect(throws: ProjectExportError.self) { try project.plan() }
}

private actor LocalProductOutput {
    var text = ""
    func add(_ data: Data) { text += String(decoding: data, as: UTF8.self) }
}

@Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/swift")), .timeLimit(.minutes(1)))
func nativeLocalPackageBuildsSharedDependenciesFromReviewedBytes() async throws {
    let project = try LocalProject(path: "Modules/Words")
    defer { try? project.files.removeItem(at: project.base) }
    try project.write("App/Package.swift", """
        import PackageDescription
        let package = Package(name: "App",
            dependencies: [.package(path: "./Modules/Words"), .package(path: "Modules/Helper")],
            targets: [.executableTarget(name: "App", dependencies: [
                .product(name: "Vocabulary", package: "Words"), "Helper"
            ])])
        """)
    try project.write("App/Sources/App/main.swift", "import Words\nimport Helper\nprint(greeting, helper)")
    try project.files.createDirectory(at: project.app.appendingPathComponent("Modules"), withIntermediateDirectories: true)
    try project.files.moveItem(at: project.words, to: project.app.appendingPathComponent("Modules/Words"))
    try project.write("App/Modules/Words/Sources/Private/Private.swift", "public let number = 42")
    try project.write("App/Modules/Words/Sources/Words/Words.swift", """
        import Foundation
        public let greeting = try! String(contentsOf: Bundle.module.url(forResource: "Message", withExtension: "txt")!,
                                          encoding: .utf8)
        """)
    try project.write("App/Modules/Helper/Package.swift", """
        import PackageDescription
        let package = Package(name: "Helper", products: [.library(name: "Helper", targets: ["Helper"])],
            dependencies: [.package(path: "../Words")],
            targets: [.target(name: "Helper", dependencies: [.product(name: "Private", package: "Words")])])
        """)
    try project.write("App/Modules/Helper/Sources/Helper/Helper.swift", "import Private\npublic let helper = number")
    let review = try project.plan()
    #expect(review.localPackages.count == 2)
    #expect(review.files.keys.filter { $0.hasSuffix("/Package.swift") }.count == 2)
    try project.files.removeItem(at: project.app)
    let execution = NativeProductExecution(approved: review)
    let output = LocalProductOutput()
    let result = try await execution.run { event in
        if case .output(let data) = event { await output.add(data) }
    }
    let text = await output.text
    #expect(result == 0)
    #expect(text.contains("letters 42"), "\(text)")
}
#endif
