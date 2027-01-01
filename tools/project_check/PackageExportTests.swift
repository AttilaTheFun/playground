import Foundation
import ShakerWorkspace
import Testing

private func exportJob(_ folder: SwiftPackageFolder, _ product: String) -> ProjectExportJob {
    ProjectExportJob(package: folder, project: nil, product: product,
                     hasUnsavedChanges: false, runID: "test", source: "")
}

private func androidID(_ job: ProjectExportJob) throws -> String {
    let project = try job.androidProject(site: ["index.html": Data("Hello".utf8)])
    let labels = try #require(project["app/src/main/res/values/strings.xml"])
    #expect(String(decoding: labels, as: UTF8.self).contains("\"\(job.name)\""))
    let settings = try #require(project["app/build.gradle"])
    let config = String(decoding: settings, as: UTF8.self)
    let line = try #require(config.range(of: #"applicationId 'org\.example\.shaker\.app[a-z0-9]+'"#, options: .regularExpression))
    return String(try #require(config[line].split(separator: "'").last))
}

@Test func exportedAppsUseTheSelectedProductForTheirFilesAndIdentity() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Suite", products: [
            .executable(name: "Red", targets: ["First"]),
            .executable(name: "Blue", targets: ["Second"]),
            .library(name: "Helpers", targets: ["Shared"])
        ], targets: [
            .executableTarget(name: "First"), .executableTarget(name: "Second"), .target(name: "Shared")
        ])
        """,
        "Sources/First/App.swift": "import SwiftUI\n@main struct First: App { var body: some Scene { WindowGroup { Text(label) } } }",
        "Sources/First/Label.swift": "let label = \"First app\"",
        "Sources/Second/App.swift": "import SwiftUI\n@main struct Second: App { var body: some Scene { WindowGroup { Text(label) } } }",
        "Sources/Second/Label.swift": "let label = \"Second app\"",
        "Sources/Shared/Library.swift": "public struct Helper {}"
    ], at: root)
    let folder = try #require(try SwiftPackageFolder(opening: directory))
    var identities = Set<String>()
    for (name, target) in [("Blue", "Second"), ("Red", "First")] {
        let job = exportJob(folder, name)
        let program = try ProjectExportInput.savedProduct(package: folder, project: nil, product: name,
                                                           hasUnsavedChanges: false, source: "")
        #expect(job.appFiles == ["Sources/\(target)/App.swift", "Sources/\(target)/Label.swift"])
        #expect(program.sources.keys.sorted() == job.appFiles)
        #expect(job.name == name)
        #expect(job.packageName == "Suite")
        identities.insert(try androidID(job))
    }
    #expect(identities.count == 2)
    for choice in ["", "Helpers", "First", "Unknown"] {
        let job = exportJob(folder, choice)
        #expect(job.appFiles.isEmpty && !job.kinds.contains(.ipa) && !job.kinds.contains(.dmg))
        #expect(throws: ProjectExportError.self) {
            try ProjectExportInput.savedProduct(package: folder, project: nil, product: choice,
                                                hasUnsavedChanges: false, source: "")
        }
    }
}

@Test func appIdentitySurvivesLossyLabelsAndSingleAppExportsKeepTheirIDs() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = "import SwiftUI\n@main struct Demo: App { var body: some Scene { WindowGroup { Text(\"OK\") } } }"
    func suite(_ products: [String]) throws -> SwiftPackageFolder {
        let entries = products.map { ".executable(name: \"\($0)\", targets: [\"Demo\"])," }
        let directory = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "My Suite", products: [
                \(entries.joined(separator: "\n"))
                .library(name: "Shared", targets: ["Shared"])
            ], targets: [.executableTarget(name: "Demo"), .target(name: "Shared")])
            """,
            "Sources/Demo/App.swift": source,
            "Sources/Shared/Library.swift": "public struct Helper {}"
        ], at: root.appendingPathComponent(UUID().uuidString))
        return try #require(try SwiftPackageFolder(opening: directory))
    }

    let prefix = String(repeating: "X", count: 50)
    let products = ["Blue-App", "BlueApp", "Blue_App", "blueapp", prefix + "A", prefix + "B"]
    let folder = try suite(products)
    let original = try suite(["Blue-App", "BlueApp"])
    var labels = Set<String>(), ids = Set<String>()
    for product in products {
        let job = exportJob(folder, product)
        #expect(job.appFiles == ["Sources/Demo/App.swift"])
        #expect(job.name.count <= 42)
        labels.insert(job.name.lowercased())
        let id = try androidID(job)
        ids.insert(id)
        let project = try job.appleProject(source: source, platform: "ios")
        let settings = try #require(project["App.xcodeproj/project.pbxproj"])
        #expect(String(decoding: settings, as: UTF8.self).contains("PRODUCT_BUNDLE_IDENTIFIER = \(id);"))
    }
    #expect(ids.count == products.count && labels.count == products.count)
    let previousID = try androidID(exportJob(original, "Blue-App"))
    #expect(try androidID(exportJob(folder, "Blue-App")) == previousID)

    let single = try suite(["Blue-App"])
    for choice in ["Blue-App", ""] {
        let job = exportJob(single, choice)
        #expect(job.name == "My Suite" && job.packageName == "My Suite")
        #expect(try androidID(job) == "org.example.shaker.appmysuite")
    }
    let library = exportJob(single, "Shared")
    #expect(library.appFiles.isEmpty && !library.kinds.contains(.iosProject))
    #expect(throws: ProjectExportError.self) {
        try ProjectExportInput(package: single, project: nil, product: "Shared", hasUnsavedChanges: false, source: "")
    }
}

@Test func exportDiscoversHelpersAddedAfterNewProjectAndRejectsLaterChanges() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let directory = try StarterApp.create(named: "My App", in: root)
    let main = directory.appendingPathComponent(StarterApp.appEntry)
    let source = try String(contentsOf: main, encoding: .utf8)
        .replacingOccurrences(of: #"Text("Hello, world!")"#, with: "Greeting()")
    #expect(source.contains("Greeting()"))
    try Data(source.utf8).write(to: main)
    let opened = try #require(try SwiftPackageFolder(opening: directory, includingResources: true))
    let entry = try opened.open(StarterApp.appEntry)
    #expect(exportJob(opened, "MyApp").kinds.contains(.macProject))

    let view = "Sources/MyApp/Views/Greeting.swift", model = "Sources/MyApp/Model/Caption.swift"
    for (path, text) in [
        view: """
        import SwiftUI
        struct Greeting: View { var body: some View { Text(caption) } }
        #Preview("Studio") { Text("Preview only") }
        """,
        model: #"let caption = "From the helper""#
    ] {
        let file = directory.appendingPathComponent(path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    #expect(throws: ProjectExportError.self) {
        try ProjectExportInput(package: opened, project: entry, product: "MyApp", hasUnsavedChanges: false, source: source)
    }
    let scan = try opened.refreshed()
    var editing = opened
    var manifest = try editing.open("Package.swift")
    manifest.draft.append(32)
    try editing.storeDraft(manifest, at: "Package.swift")
    let parked = try editing.adoptingIndex(of: scan)
    #expect(parked.hasDraft("Package.swift"))
    #expect(exportJob(parked, "MyApp").appFiles.isEmpty)

    let current = try opened.adoptingIndex(of: scan)
    let job = exportJob(current, "MyApp")
    #expect(job.appFiles == [StarterApp.appEntry, view, model].sorted())
    #expect(job.kinds.contains(.website) && job.kinds.contains(.ipa) && job.kinds.contains(.dmg))
    #expect(!job.kinds.contains(.macProject) && !job.kinds.contains(.iosProject))
    func capture() throws -> ProjectProgram {
        try ProjectExportInput.savedProduct(package: current, project: entry, product: job.product,
                                            hasUnsavedChanges: false, source: source)
    }
    let saved = try capture()
    let inputs = try ProjectExportInput.appleApplications(saved)
    try ProjectExportInput.validateDirectBuild(inputs)
    #expect(inputs.contains { $0.contains("From the helper") })
    #expect(!inputs.contains { $0.contains("Preview only") })
    try Data().write(to: directory.appendingPathComponent("Sources/MyApp/Later.swift"))
    #expect(throws: ProjectProgram.Issue.changed) { try capture() }
    #expect(throws: ProjectProgram.Issue.changed) { try saved.validate() }
}

@Test func aCustomSourceLayoutKeepsItsOwnExportChoices() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let directory = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Study", dependencies: [
            .package(url: "\(BundledShaker.shakerURL)", exact: "\(BundledShaker.shakerVersion)")
        ], targets: [.executableTarget(name: "Study", path: "Study")])
        """,
        "Study/StudyApp.swift": "@main struct StudyApp { static func main() {} }",
        "Study/Model/Settings.swift": "let scale = 9.8"
    ], at: root)
    try Data("solid Moon\nendsolid Moon\n".utf8).write(to: directory.appendingPathComponent("Moon.stl"))
    let folder = try #require(try SwiftPackageFolder(opening: directory, includingResources: true))
    #expect(folder.openingSource(for: "Study") == "Study/StudyApp.swift")
    let scale = "Study/Model/Settings.swift"
    #expect(folder.openingSource(for: "Study", restoring: scale) == scale)
    for product in ["Study", ""] {
        let job = exportJob(folder, product)
        #expect(job.appFiles.count == 2)
        #expect(job.models == [.asset("Moon.stl")])
    }
}
