import Foundation
@_spi(Office) import ShakerMedia
import Testing

// A 4 × 2 solid color PNG with alpha 128 throughout.
private let translucent = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAYAAAB/qH1jAAAABHNCSVQICAgIfAhkiAAAABNJREFUCJlj7HBRamBAAkwMaAAALYwBcqEAsOkAAAAASUVORK5CYII=")!

@Test func slidePreviewResamplesPixelsAndKeepsAlpha() throws {
    let png = try #require(LinuxSlidePreview.resized(translucent, width: 2, height: 1))
    let size = try SlideElement.imageSize(png)
    #expect(size.width == 2 && size.height == 1)
    #expect(png[24] == 8 && png[25] == 6) // 8-bit RGBA

    // The first pixel of the first scanline is unchanged by all PNG filters.
    let id = try #require(png.range(of: Data("IDAT".utf8)))
    let length = png[..<id.lowerBound].suffix(4).reduce(0) { ($0 << 8) | Int($1) }
    let scanline = try OfficeDeflate.inflateZlib(Data(png[id.upperBound...].prefix(length)), limit: 9)
    try #require(scanline.count == 9)
    #expect(scanline[4] == 128)
}

@Test func slidePreviewConvertsJPEGToPNG() throws {
    // The 2 × 2 synthetic grayscale checker from DeckPDFTests.
    let jpeg = try #require(Data(base64Encoded:
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIs" +
        "IxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAB//EABwQAAIC" +
        "AgMAAAAAAAAAAAAAAAECAwQABQYhUf/aAAgBAQAAPwAUk5Buo5GRNvfVFJCqtlwAPB3n/9k="))
    let png = try #require(LinuxSlidePreview.resized(jpeg, width: 1, height: 1))
    #expect(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
    let size = try SlideElement.imageSize(png)
    #expect(size.width == 1 && size.height == 1)
    let checker = try LinuxSlidePreview.image(jpeg)
    #expect(checker.width == 2 && checker.height == 2)
    let paths = try TraceSettings(threshold: 0.25, smoothing: 0, minimumArea: 0).trace(checker)
    #expect(try paths.render().pixels == [255, 255, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0])
}

@Test func reviewingAnImageKeepsTheExactBitmapAndFlattensPNGAlphaOnWhite() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let url = folder.appendingPathComponent("New draft.png")
    try translucent.write(to: url)
    let choice = try LinuxImageSelection(path: url.path)
    #expect(choice.name == "New draft.png")
    #expect(choice.image.width == 4 && choice.image.height == 2)
    #expect(Array(choice.image.pixels.prefix(3)) == [195, 161, 144])
    #expect(try RGBImage(bmp: choice.data) == choice.image)
    #expect(try Data(contentsOf: url) == translucent)
    let original = try ImageInput.initial.render([]).bmp()
    try original.write(to: url)
    let bitmap = try LinuxImageSelection(path: url.path)
    #expect(bitmap.data == original)
    try Data("not a picture".utf8).write(to: url)
    #expect(try RGBImage(bmp: bitmap.data) == bitmap.image)
    #expect(try RGBImage(bmp: choice.data) == choice.image)
    #expect(throws: LinuxImageSelection.Failure.format) { try LinuxImageSelection(path: url.path) }
    try Data(count: MediaDocument.resourceByteLimit + 1).write(to: url)
    #expect(throws: LinuxImageSelection.Failure.format) { try LinuxImageSelection(path: url.path) }
    let link = folder.appendingPathComponent("Link.bmp")
    try files.createSymbolicLink(at: link, withDestinationURL: url)
    #expect(throws: OfficeFileIssue.unreadable) { try LinuxImageSelection(path: link.path) }
    #expect(throws: OfficeFileIssue.path) { try LinuxImageSelection(path: "New draft.png") }
}

@Test func slidePreviewRejectsBadDataAndDimensions() {
    for value in [Int.min, 0, 2049, Int.max] {
        #expect(LinuxSlidePreview.resized(translucent, width: value, height: 1) == nil)
        #expect(LinuxSlidePreview.resized(translucent, width: 1, height: value) == nil)
    }
    #expect(LinuxSlidePreview.resized(Data(), width: 1, height: 1) == nil)
    #expect(LinuxSlidePreview.resized(translucent.prefix(45), width: 1, height: 1) == nil)
    let oversized = translucent + Data(count: 4 * 1024 * 1024)
    #expect(LinuxSlidePreview.resized(oversized, width: 1, height: 1) == nil)
}
