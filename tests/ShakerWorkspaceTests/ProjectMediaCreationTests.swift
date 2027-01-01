import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

#if canImport(Darwin) || canImport(Glibc)
private typealias Creation = ProjectMediaCreation
private let artwork = "Sources/Art/Resources/Sea.bmp"
private let sound = "Sources/Art/Resources/Bell.wav"
private let manifest = """
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Sample",
    products: [.library(name: "Art", targets: ["Art"])],
    dependencies: [.package(path: "../Shaker")],
    targets: [
        .target(name: "Art", dependencies: [
            .product(name: "ShakerEditor", package: "Shaker"),
            .product(name: "ShakerMedia", package: "Shaker"),
        ], exclude: ["Reserved.swift"], sources: ["Documents"], resources: [.copy("Resources")]),
        .target(name: "Partial", dependencies: [.product(name: "ShakerMedia", package: "Shaker")]),
    ])
"""

private func withArtwork(_ run: (URL, SwiftPackageFolder, Creation.Location) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
    let files: [String: Data] = [
        "Package.swift": Data(manifest.utf8),
        "Editor.swift": Data(ProjectTemplate.editor.utf8),
        "Sources/Art/Documents/Old.swift": Data("struct Old {}".utf8),
        "Sources/Art/Documents/Sub/Other.swift": Data("struct Other {}".utf8),
        "Sources/Partial/Unused.swift": Data("struct Unused {}".utf8),
        "Sources/Art/Hidden.wav": Data(),
        "Sources/Art/Resources/Broken.bmp": Data(),
        "Resources/Picture.bmp": Data(),
        artwork: try RGBImage(width: 1, height: 1, pixels: [2, 3, 4]).bmp(),
        sound: try PCMBuffer(sampleRate: 44100, channels: 1, samples: [11, 23]).wav(),
    ]
    _ = try ProjectBundle.create(at: root, files: files)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    let choices = Creation.locations(in: package)
    #expect(choices.count == 1)
    let location = try #require(choices.first)
    #expect(location.target == "Art" && location.directory == "Sources/Art/Documents")
    #expect(location.resources == [sound, "Sources/Art/Resources/Broken.bmp", artwork])
    try run(root, package, location)
}

@Test func newMediaBelongsToTheDeclaredTargetAndOpensInTheEditor() throws {
    try withArtwork { root, package, location in
        let samples: [(String, Creation.Source)] = [
            ("Sea View", .gradient), ("Tone", .tone), ("Talk", .deck), ("Letter", .document), ("Budget", .spreadsheet),
            ("Foto.swift", .resource(artwork)), ("Écho", .resource(sound)),
        ]
        var current = package
        for (name, source) in samples {
            let new = try Creation(named: name, source: source, at: location, in: current)
            #expect(new.package.paths(forProduct: "Art")?.contains(new.path) == true)
            #expect(new.package.summary?.sourceTarget(containing: new.path) == "Art")
            let content = try ProjectContent.read(new.package)
            let item = try #require(content.items(in: new.path).first)
            let entry = try #require(content.media(item))
            let resolved = try entry.resourcePaths.isEmpty ? entry : ProjectMedia(entry, in: new.package).document
            #expect(resolved == new.document)
            let text = try String(contentsOf: root.appendingPathComponent(new.path), encoding: .utf8)
            #expect(try resolved.swiftSource() == text && !text.contains("base64"))
            if case .resource(let original) = source { #expect(resolved.resourcePath == original) }
            var editable = try new.package.open(new.path)
            editable.draft = Data((text + "\n").utf8)
            try editable.save()
            current = try new.package.refreshed()
        }
        #expect(try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8) == manifest)
        #expect(try Data(contentsOf: root.appendingPathComponent(artwork)) == RGBImage(width: 1, height: 1, pixels: [2, 3, 4]).bmp())
        #expect(try Data(contentsOf: root.appendingPathComponent(sound)) == PCMBuffer(sampleRate: 44100, channels: 1, samples: [11, 23]).wav())
    }
}

@Test func newMediaRejectsInvalidNamesAndNeverOverwritesSources() throws {
    try withArtwork { root, package, location in
        for name in ["", "  ", "..", "../Gone", "a/b", "a\\b", "Bad.swift.swift", "main", "Editor.swift",
                     "Package", "Picture.bmp", ".hidden", "a\nb", String(repeating: "x", count: 200)] {
            #expect(throws: Creation.Issue.name) { try Creation.path(named: name, at: location, in: package) }
        }
        for name in ["old", "Other.swift"] {
            #expect(throws: Creation.Issue.duplicate) {
                try Creation(named: name, source: .tone, at: location, in: package)
            }
        }
        let existing = root.appendingPathComponent("Sources/Art/Documents/Latest.swift")
        try Data("untouched".utf8).write(to: existing)
        #expect(throws: Creation.Issue.duplicate) { try Creation(named: "Latest", source: .gradient, at: location, in: package) }
        let link = root.appendingPathComponent("Sources/Art/Documents/Alias.swift")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: existing)
        #expect(throws: ProjectError.self) { try Creation(named: "Alias", source: .tone, at: location, in: package) }
        #expect(try Data(contentsOf: existing) == Data("untouched".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == existing.path)
    }
}

@Test func newMediaRestrictsResourcesAndRespectsEditorConfiguration() throws {
    try withArtwork { root, package, location in
        for path in ["Resources/Picture.bmp", "Sources/Art/Hidden.wav", "Sources/Art/Resources/../Hidden.wav"] {
            #expect(throws: Creation.Issue.resource) {
                try Creation(named: "Unsafe", source: .resource(path), at: location, in: package)
            }
        }
        #expect(throws: MediaFailure.invalidImage) {
            try Creation(named: "Unsafe", source: .resource("Sources/Art/Resources/Broken.bmp"), at: location, in: package)
        }
        let config = "import ShakerEditorDescription\nlet editors = EditorConfiguration(editors: [.audio], navigator: .content)"
        try Data(config.utf8).write(to: root.appendingPathComponent("Editor.swift"))
        #expect(try Creation.sources(at: location, in: package) == [.tone, .resource(sound)])
        #expect(throws: Creation.Issue.editor) { try Creation(named: "Unsafe", source: .gradient, at: location, in: package) }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(location.directory + "/Unsafe.swift").path))
        let next = try Creation(named: "Allowed", source: .tone, at: location, in: package)
        #expect(try ProjectContent.read(next.package).items(in: next.path).count == 1)
    }
}

@Test func newMediaRefusesStaleManifestUnlistedFoldersAndSubstitution() throws {
    try withArtwork { root, package, location in
        let unlisted = try #require(try SwiftPackageFolder(opening: root))
        #expect(Creation.locations(in: unlisted).isEmpty)
        let file = root.appendingPathComponent("Package.swift")
        try Data((manifest + "\n").utf8).write(to: file)
        #expect(throws: Creation.Issue.stale) { try Creation(named: "New", source: .tone, at: location, in: package) }
        try Data(manifest.utf8).write(to: file)
        let sourceFolder = root.appendingPathComponent(location.directory)
        let other = root.appendingPathComponent("Saved")
        try FileManager.default.moveItem(at: sourceFolder, to: other)
        try FileManager.default.createSymbolicLink(at: sourceFolder, withDestinationURL: other)
        #expect(throws: Creation.Issue.stale) { try Creation(named: "New", source: .tone, at: location, in: package) }
        #expect(!FileManager.default.fileExists(atPath: other.appendingPathComponent("New.swift").path))
    }
}
#endif
