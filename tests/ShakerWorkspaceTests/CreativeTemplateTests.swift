import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerWorkspace
import Testing

/// Literal metadata fixture. Neither discovery nor template creation may
/// compile the dependency or execute a package manifest.
private let creativeManifest = """
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Shaker",
    products: [
        .library(name: "ShakerEditor", targets: ["ShakerEditor"]),
        .library(name: "ShakerMedia", targets: ["ShakerMedia"]),
        .library(name: "ShakerEditorDescription", targets: ["ShakerEditorDescription"]),
    ],
    targets: [
        .target(name: "ShakerEditor"),
        .target(name: "ShakerMedia"),
        .target(name: "ShakerEditorDescription"),
    ]
)
"""

private func withCreativePackage(_ work: (URL, PackageDirectory) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("Creative Projects " + UUID().uuidString, isDirectory: true)
    let dependency = root.appendingPathComponent("Workshop-4/Shaker", isDirectory: true)
    try FileManager.default.createDirectory(at: dependency, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try Data(creativeManifest.utf8).write(to: dependency.appendingPathComponent("Package.swift"))
    let grant = try #require(try PackageDirectory(opening: dependency, matching: dependency.path))
    try work(root, grant)
}

@Test(arguments: CreativeTemplate.allCases)
func creativeTemplateProvidesEditableContentAndBundledMedia(_ variant: CreativeTemplate) throws {
    try withCreativePackage { _, grant in
        let target = grant.url.deletingLastPathComponent().appendingPathComponent("My Album.shaker", isDirectory: true)
        #expect(try CreativeTemplate.dependencyPath(for: target, shaker: grant) == "../Shaker")
        #expect(try variant.create(at: target, shaker: grant).path == target.path)
        let folder = try #require(try SwiftPackageFolder(opening: target, includingResources: true))
        let package = try #require(folder.summary)
        #expect(package.name == "My Album")
        #expect(package.libraries["CreativeAlbum"] == ["CreativeAlbum", "AlbumModels"])
        #expect(package.localTargets(requiredBy: "CreativeAlbum") == ["AlbumModels", "CreativeAlbum"])
        #expect(package.targets["CreativeAlbum"]?.path == ".")
        #expect(package.targets["CreativeAlbum"]?.sources == ["Sources/CreativeAlbum"])
        #expect(package.targets["CreativeAlbum"]?.resources == ["Resources/CreativeAlbum"])
        #expect(package.targets["CreativeAlbumTests"]?.kind == .test)
        #expect(package.targets["CreativeAlbumTests"]?.path == "Tests/CreativeAlbum")
        #expect(package.sourceTarget(containing: "Sources/AlbumModels/Torus.swift") == "AlbumModels")
        #expect(package.sourceTarget(containing: "Tests/CreativeAlbum/AlbumTests.swift") == nil)
        let sources = folder.paths.filter { $0.hasPrefix("Sources/") }
        #expect(folder.paths(forProduct: "CreativeAlbum") == ["Package.swift"] + sources)
        // A root-based target still needs the author's local editor macros.
        #expect(throws: ProjectProgram.Issue.unsupportedDependency) {
            try ProjectProgram(package: folder, building: "CreativeAlbum")
        }
        let content = try ProjectContent.read(folder)
        #expect(content.problem == nil && content.configuration.navigator == .content)
        #expect(content.configuration.allowsSource == (variant == .full))
        #expect(content.documents.count == 3 && content.items.count == 4)
        #expect(content.gallery.map(\.primary.name).sorted() == ["Chime", "Daybreak", "Sun Ring"])
        let ring = try #require(content.documents.first(where: { $0.primary.name == "Sun Ring" }))
        #expect(ring.representations.count == 2)
        let model = try #require(ring.representations.compactMap { content.studio($0) }.first)
        #expect(model.objects.first?.shape == "torus" && model.objects.first?["radius"] == 0.72)
        let update = try #require(try model.setting("radius", to: 0.9).change)
        let changed = try content.rewrite(update.edit, siteID: update.siteID, field: update.field)
        #expect(changed.path == "Sources/CreativeAlbum/SunRing.swift" && changed.source.contains("radius: 0.9"))
        let shared = try content.rewrite(.setDefault("0.2"), siteID: model.siteID, field: "tube")
        #expect(shared.path == "Sources/AlbumModels/Torus.swift")
        #expect(shared.source.contains(#"@Editable("Tube radius (m)", range: 0.03...0.25) public var tube: Double = 0.2"#))
        #expect(!shared.source.contains("@Editable(value:"))
        for entry in content.items {
            guard let media = content.media(entry) else { continue }
            let snapshot = try ProjectMedia(media, in: folder)
            try snapshot.check(in: folder)
            switch snapshot.document {
            case .image(let input): #expect(try input.render().width == 360)
            case .audio(let input): #expect(try input.render().sampleRate == 44_100)
            case .deck, .document, .spreadsheet: Issue.record("The album starts with one image and one sound.")
            }
        }
        let exported = try ProjectBundle.files(in: ProjectExport.sourceZIP(folder))
        #expect(exported.count == 10)
        #expect(exported["Tests/CreativeAlbum/AlbumTests.swift"] != nil)
        #expect(exported["Resources/CreativeAlbum/Daybreak.bmp"] != nil)
        #expect(exported["Resources/CreativeAlbum/Chime.wav"] != nil)
        #expect(!exported.keys.contains(where: { $0.hasPrefix("Shaker/") }))
        let manifest = String(decoding: try #require(exported["Package.swift"]), as: UTF8.self)
        #expect(manifest.contains(#".package(path: "../Shaker")"#))
        #expect(!manifest.contains(grant.url.path) && !manifest.contains(target.path))
        #if canImport(Darwin) || canImport(Glibc)
        let choice = try #require(ProjectMediaCreation.locations(in: folder).first)
        #expect(choice.target == "CreativeAlbum")
        #expect(choice.directory == "Sources/CreativeAlbum")
        #expect(choice.resources == ["Resources/CreativeAlbum/Chime.wav", "Resources/CreativeAlbum/Daybreak.bmp"])
        let choices = try ProjectMediaCreation.sources(at: choice, in: folder)
        #expect(choices == [.gradient, .tone, .deck, .document, .spreadsheet] + choice.resources.map(ProjectMediaOptions.Source.resource))
        #endif
        #if os(macOS) || os(Linux)
        do {
            _ = try NativeProductPlan(package: folder, product: "CreativeAlbum")
            Issue.record("Creating the project must not approve a build dependency.")
        } catch NativeProductPlan.Issue.localPackage(let name, at: let url) {
            #expect(name == "Shaker" && url.path == grant.url.path)
        }
        for module in ["ShakerEditor", "ShakerMedia"] {
            let directory = grant.url.appendingPathComponent("Sources/" + module)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("// Source inventory only".utf8).write(to: directory.appendingPathComponent("Module.swift"))
        }
        let plan = try NativeProductPlan(package: folder, product: "CreativeAlbum", localPackages: [grant])
        #expect(plan.buildOnly)
        #expect(plan.files["Tests/CreativeAlbum/AlbumTests.swift"] == nil)
        #expect(plan.files["Editor.swift"] == nil)
        for path in sources + ["Resources/CreativeAlbum/Chime.wav", "Resources/CreativeAlbum/Daybreak.bmp"] {
            #expect(plan.files[path] == exported[path])
        }
        let staged = String(decoding: try #require(plan.files["Package.swift"]), as: UTF8.self)
        #expect(staged.contains(#".copy("Resources/CreativeAlbum")"#))
        #endif
        #expect(throws: CocoaError.self) { try variant.create(at: target, shaker: grant) }
        #expect(try ProjectBundle.files(in: ProjectExport.sourceZIP(folder)) == exported)
    }
}

#if canImport(Darwin) || canImport(Glibc)
@Test func newAlbumMediaAndRendersStayInTheDeclaredModule() throws {
    try withCreativePackage { _, grant in
        let target = grant.url.deletingLastPathComponent().appendingPathComponent("Album.shaker")
        _ = try CreativeTemplate.contentOnly.create(at: target, shaker: grant)
        var folder = try #require(try SwiftPackageFolder(opening: target, includingResources: true))
        let originals = try ProjectBundle.files(in: ProjectExport.sourceZIP(folder))
        let cases: [(String, String, MediaAssetAction)] = [
            ("Morning", "Daybreak.bmp", .freeze), ("Bell", "Chime.wav", .flatten),
        ]
        for (name, leaf, action) in cases {
            let asset = "Resources/CreativeAlbum/" + leaf
            let location = try #require(ProjectMediaCreation.locations(in: folder).first)
            let created = try ProjectMediaCreation(named: name, source: .resource(asset), at: location, in: folder)
            #expect(created.path == "Sources/CreativeAlbum/\(name).swift")
            #expect(created.package.summary?.sourceTarget(containing: created.path) == "CreativeAlbum")
            let saved = try ProjectMediaSave(action, document: created.document,
                                             sourcePath: created.path, in: created.package)
            #expect(saved.path.hasPrefix("Resources/CreativeAlbum/Render-"))
            var file = try saved.package.open(created.path)
            file.draft = Data(saved.source.utf8)
            try file.save()
            folder = try saved.package.refreshed()
            let reopened = try ProjectMedia(MediaDocument(swiftSource: saved.source), in: folder)
            #expect(reopened.paths == (action == .freeze ? [asset, saved.path] : [saved.path]))
            let render = try Data(contentsOf: target.appendingPathComponent(saved.path))
            let exported = try ProjectBundle.files(in: ProjectExport.sourceZIP(folder))
            #expect(exported[asset] == originals[asset])
            #expect(exported["Package.swift"] == originals["Package.swift"])
            #expect(exported[created.path] == Data(saved.source.utf8))
            #expect(exported[saved.path] == render)
        }
    }
}
#endif

@Test func creativeAlbumInspectorAndStudioShareTheGeneratedRing() throws {
    try withCreativePackage { _, grant in
        let target = grant.url.deletingLastPathComponent().appendingPathComponent("Album.shaker")
        let root = try CreativeTemplate.contentOnly.create(at: target, shaker: grant)
        let project = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
        let content = try ProjectContent.read(project)
        let site = try #require(content.index.sites.first { $0.name == "Sun Ring" })
        let fields = Dictionary(uniqueKeysWithValues: site.fields.map { ($0.name, $0) })
        #expect(fields["radius"]?.label == "Ring radius (m)")
        #expect(fields["tube"]?.label == "Tube radius (m)")
        #expect(fields["rotationY"]?.label == "Turn around Y (rad)")
        #expect(fields["scale"]?.label == "Overall scale (×)")
        #expect(fields["roughness"]?.label == "Surface roughness")
        #expect(Set(site.fields.compactMap(\.label)).count == 16)
        let radius = try #require(fields["radius"]?.range)
        let tube = try #require(fields["tube"]?.range)
        #expect(tube.upperBound < radius.lowerBound)

        let studio = try #require(content.items.compactMap { content.studio($0) }.first)
        let torus = try #require(studio.objects.first)
        #expect(torus.fields.map(\.name) == site.fields.map(\.name))
        for field in torus.fields {
            #expect(fields[field.name]?.range == field.range)
            #expect(field.range.contains(field.value))
        }
        let zoom = try #require(try studio.setting("scale", to: 1.25).change)
        let instance = try content.rewrite(zoom.edit, siteID: zoom.siteID, field: zoom.field)
        #expect(instance.source.contains("Torus(radius: 0.72, scale: 1.25)"))
        let edited = content.replacingSource(at: instance.path, with: instance.source, revision: "scaled")
        let changed = try edited.rewrite(.setDefault("0.55"), siteID: site.id, field: "radius")
        let updated = edited.replacingSource(at: changed.path, with: changed.source, revision: "default")
        let beforeReset = try #require(updated.items.compactMap { updated.studio($0) }.first?.objects.first)
        #expect(beforeReset["radius"] == 0.72 && beforeReset["scale"] == 1.25)
        let reset = try updated.rewrite(.removeOverride, siteID: site.id, field: "radius")
        #expect(reset.source.contains("Torus(scale: 1.25)"))
        let inherited = updated.replacingSource(at: reset.path, with: reset.source, revision: "reset")
        let afterReset = try #require(inherited.items.compactMap { inherited.studio($0) }.first?.objects.first)
        #expect(afterReset["radius"] == 0.55 && afterReset["scale"] == 1.25)
    }
}

@Test func creativeTemplateAllowsSeparateParentsAndUsesTheSelectedFolderIdentity() throws {
    try withCreativePackage { root, grant in
        let projects = root.appendingPathComponent("Saved Albums/Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let destination = projects.appendingPathComponent("Album.shaker", isDirectory: true)
        let expected = "../../../Workshop-4/Shaker"
        #expect(try CreativeTemplate.dependencyPath(for: destination, shaker: grant) == expected)
        let url = try CreativeTemplate.contentOnly.create(at: destination, shaker: grant)
        let text = try String(contentsOf: url.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(text.contains(expected) && !text.contains(root.path))
    }
}

@Test func creativeTemplateRejectsUnsafeOrAmbiguousDependencySelections() throws {
    try withCreativePackage { root, grant in
        let manager = FileManager.default
        let destination = root.appendingPathComponent("Album.shaker")
        let nested = grant.url.appendingPathComponent("Album.shaker")
        #expect(throws: CreativeTemplate.Issue.location) { try CreativeTemplate.full.create(at: nested, shaker: grant) }
        let alias = root.appendingPathComponent("Alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: grant.url.deletingLastPathComponent())
        #expect(throws: ProjectError.self) {
            try CreativeTemplate.full.create(at: alias.appendingPathComponent("Album.shaker"), shaker: grant)
        }
        for name in ["My Shaker", ".Hidden", "bazel-out", "A\"B"] {
            let url = root.appendingPathComponent(name)
            try manager.copyItem(at: grant.url, to: url)
            let selection = try #require(try PackageDirectory(opening: url))
            #expect(throws: CreativeTemplate.Issue.spelling) {
                try CreativeTemplate.full.create(at: destination, shaker: selection)
            }
        }
        let manifest = grant.url.appendingPathComponent("Package.swift")
        let alternate = grant.url.appendingPathComponent("Package@swift-6.4.swift")
        try Data(creativeManifest.utf8).write(to: alternate)
        #expect(throws: CreativeTemplate.Issue.ambiguousManifest) {
            try CreativeTemplate.full.create(at: destination, shaker: grant)
        }
        try manager.removeItem(at: alternate)
        let invalid = creativeManifest.replacingOccurrences(of: "ShakerMedia", with: "OtherProduct")
        for text in [invalid, creativeManifest + "\nprint(123)", creativeManifest + creativeManifest] {
            try Data(text.utf8).write(to: manifest)
            #expect(throws: CreativeTemplate.Issue.package) { try CreativeTemplate.full.create(at: destination, shaker: grant) }
        }
        try manager.removeItem(at: manifest)
        let replacement = root.appendingPathComponent("Other.swift")
        try Data(creativeManifest.utf8).write(to: replacement)
        try manager.createSymbolicLink(at: manifest, withDestinationURL: replacement)
        #expect(throws: Error.self) { try CreativeTemplate.full.create(at: destination, shaker: grant) }
        #expect(!manager.fileExists(atPath: destination.path))
    }
}

@Test func creativeTemplateRejectsReplacedSelection() throws {
    try withCreativePackage { root, grant in
        let manager = FileManager.default
        let moved = root.appendingPathComponent("Moved")
        let destination = root.appendingPathComponent("Album.shaker")
        try manager.moveItem(at: grant.url, to: moved)
        try manager.createSymbolicLink(at: grant.url, withDestinationURL: moved)
        #expect(try PackageDirectory(opening: grant.url, matching: grant.url.path) == nil)
        #expect(throws: ProjectError.unsafeFile) {
            try CreativeTemplate.full.create(at: destination, shaker: grant)
        }
        #expect(!manager.fileExists(atPath: destination.path))
    }
}

#if canImport(Darwin) || canImport(Glibc)
@Test func presentationPublishesPicturesBeforeOneSourceChange() throws {
    try withCreativePackage { _, grant in
        let target = grant.url.deletingLastPathComponent().appendingPathComponent("Talk.shaker")
        _ = try ProjectTemplate.deck.create(at: target)
        let folder = try #require(try SwiftPackageFolder(opening: target, includingResources: true))
        let input = "Sources/Slides/Presentation.swift"
        let original = try folder.open(input).original
        #expect(ProjectMediaSave.destination(for: input, in: folder) == "Resources/Slides")
        let a = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAF0lEQVR4nAXBAQEAAACCIJ433UAkQ8EBOtIFezr++0YAAAAASUVORK5CYII="))
        let b = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR4nGP4z8DA8J8BSgAAGfQC/vIq8iEAAAAASUVORK5CYII="))
        let deck = try Deck(slides: [Slide(elements: [Deck().picture(a), Deck().picture(b), Deck().picture(a)])])
        let prepared = try ProjectMediaSave(.storePictures(.deck(deck)), document: .deck(.starter),
                                            sourcePath: input, in: folder)
        let paths = prepared.snapshot.paths
        try #require(paths.count == 2)
        #expect(paths.allSatisfy { $0.hasPrefix("Resources/Slides/Picture-") })
        #expect(!prepared.source.contains("iVBOR"))
        var file = try prepared.package.open(input)
        #expect(file.original == original)
        file.draft = Data(prepared.source.utf8)
        try file.save()
        let saved = try prepared.package.refreshed()
        let opened = try ProjectMedia(MediaDocument(swiftSource: prepared.source), in: saved)
        #expect(opened.document == prepared.snapshot.document)
        file = try saved.open(input)
        file.draft = original
        try file.save()
        let exported = try ProjectBundle.files(in: ProjectExport.sourceZIP(saved.refreshed()))
        #expect(exported[input] == original)
        #expect(exported[paths[0]] == a)
        #expect(exported[paths[1]] == b)
    }
}
#endif
