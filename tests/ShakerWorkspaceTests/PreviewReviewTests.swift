import Foundation
import ShakerWorkspace
import Testing

@Test func resumingPreviewApprovesAMarkedCompanionOnlyForTheCurrentProduct() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let app = "Sources/Card/App.swift"
    let greeting = "Sources/Card/Greeting.swift"
    let other = "Sources/Archive/Greeting.swift"
    let package = try ExampleLibrary.create([
        "Package.swift": """
        import PackageDescription
        let package = Package(name: "Notes", targets: [
            .executableTarget(name: "Card"), .executableTarget(name: "Archive")
        ])
        """,
        app: ProjectPreviewFixture.entry,
        greeting: ProjectPreviewFixture.companion,
        other: ProjectPreviewFixture.companion
    ], at: root)
    let folder = try #require(try SwiftPackageFolder(opening: package))
    let selected = try folder.open(app)
    let companion = try folder.open(greeting).file
    let unrelated = try folder.open(other).file
    let program = try ProjectProgram(package: folder, product: "Card", file: selected)
    let compiled = program.sources.keys.map { folder.root.appendingPathComponent($0) }
    var pending = PreviewReview(paths: [companion.path, unrelated.path])
    let request = pending.scoped(to: folder, product: "Card", file: selected.file)
    #expect(request.paths == [companion.path])
    #expect(pending.approving(request, compiled: [selected.file]) == nil)
    // An edit outside this product neither invalidates nor joins the approval.
    pending.set(unrelated, required: true)
    try program.validate()
    let approved = try #require(pending.approving(request, compiled: compiled))
    #expect(approved.scoped(to: folder, product: "Card", file: selected.file).isEmpty)
    #expect(PreviewReview(paths: approved.paths).paths == [unrelated.path])
    var next = approved
    next.set(companion, required: true)
    #expect(!next.scoped(to: folder, product: "Card", file: selected.file).isEmpty)
    #expect(next.approving(request, compiled: compiled) == nil)
}

@Test func aLaterEditCannotInheritAReviewEvenAtTheSamePath() throws {
    let file = URL(fileURLWithPath: "/project/App.swift")
    let helper = URL(fileURLWithPath: "/project/Helper.swift")
    var pending = PreviewReview(paths: [file.path])
    let request = pending.scoped(to: nil, product: "", file: file)
    pending.set(file, required: true)
    #expect(pending.approving(request, compiled: [file]) == nil)
    let next = pending.scoped(to: nil, product: "", file: file)
    pending.set(helper, required: true)
    #expect(pending.approving(next, compiled: [file, helper]) == nil)
    #expect(pending.contains(file) && pending.contains(helper))
    let approved = try #require(pending.approving(next, compiled: [file]))
    #expect(approved.paths == [helper.path])
}
