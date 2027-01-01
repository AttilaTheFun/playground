import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

private struct GalleryPackage {
    let url: URL
    let folder: SwiftPackageFolder
    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".shaker")
        self.url = url
        _ = try ProjectTemplate.library.create(at: url)
        folder = try #require(try SwiftPackageFolder(opening: url, includingResources: true))
    }

    func remove() throws { try FileManager.default.removeItem(at: url) }
}

private func expectPNG(_ result: ContentProjection?, width: Int, height: Int) throws -> Data {
    guard case let .picture(png) = result, png.count >= 24 else {
        Issue.record("Missing picture")
        return Data()
    }
    #expect(png.prefix(8).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10]))
    #expect(png[16..<20].reduce(0) { $0 * 256 + Int($1) } == width)
    #expect(png[20..<24].reduce(0) { $0 * 256 + Int($1) } == height)
    return png
}

@Test func thumbnailReflectsRealAssetEffectsAndRevision() async throws {
    let project = try GalleryPackage()
    defer { try? project.remove() }
    let source = ImageInput.gradient(width: 900, height: 270, first: 0x102030, last: 0x50D0AB)
    let recipe = ImageRecipe(source: source)
    let path = "Sources/ProjectLibrary/Landscape.swift"
    let previews = ContentProjections()
    func image(_ recipe: ImageRecipe) async throws -> Data {
        let content = ProjectContent(sources: [path: try MediaDocument.image(recipe).swiftSource()])
        let item = try #require(content.documents.first)
        let key = ContentProjections.Key(project: project.folder.directory.identity, document: item.id, revision: UUID())
        let projection = try await previews.image(key, document: item, content: content, folder: project.folder)
        return try expectPNG(projection, width: 448, height: 134)
    }
    let first = try await image(recipe)
    let second = try await image(recipe.replacing(effects: [.invert]))
    #expect(!first.isEmpty && first != second)
}

@Test func thumbnailBoundsParallelWorkAndTracksTheUnderlyingAudio() async throws {
    let project = try GalleryPackage()
    defer { try? project.remove() }
    let document = MediaDocument.audio(AudioRecipe(source: .tone(frequency: 440, duration: 0.35, wave: .triangle)))
    let content = ProjectContent(sources: ["Tone.swift": try document.swiftSource()])
    let item = try #require(content.documents.first)
    let previews = ContentProjections()
    let count = try await withThrowingTaskGroup(of: Int.self) { group in
        for _ in 0..<12 {
            group.addTask {
                let key = ContentProjections.Key(project: project.folder.directory.identity, document: item.id, revision: UUID())
                let result = try await previews.image(key, document: item, content: content, folder: project.folder)
                guard case let .sound(peaks, duration) = result else { return 0 }
                return peaks.count == 160 && duration > 0.34 && duration < 0.36 && peaks.contains { $0 > 0 } ? 1 : 0
            }
        }
        var completed = 0
        for try await value in group { completed += value }
        return completed
    }
    #expect(count == 12)
}

@Test func thumbnailUsesOnlyRecognizedModelsAndRegisteredResources() async throws {
    let project = try GalleryPackage()
    defer { try? project.remove() }
    let content = ProjectContent(sources: [
        "Assembly.swift": """
        let display = Scene("Studio") {
            Node("ball", geometry: .sphere(radius: 0.5))
        }
        """,
    ])
    let item = try #require(content.documents.first)
    let result = try await ContentProjection.render(item, content: content, folder: project.folder)
    _ = try expectPNG(result, width: 384, height: 240)
    let recipe = MediaDocument.image(ImageRecipe(source: .resource("Resources/ProjectLibrary/Missing.bmp")))
    let missing = ProjectContent(sources: ["Cover.swift": try recipe.swiftSource()])
    let empty = try #require(missing.documents.first)
    await #expect(throws: MediaFailure.invalidResource) {
        try await ContentProjection.render(empty, content: missing, folder: project.folder)
    }
    let untrusted = ProjectContent(sources: ["Content.swift": """
        #Editor("Opaque") { makeSomething() }
        func makeSomething() -> String { fatalError() }
        """])
    #expect(untrusted.documents.isEmpty)
}
