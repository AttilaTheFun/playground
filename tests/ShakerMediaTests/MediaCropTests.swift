import Foundation
import ShakerMedia
import Testing

private func cropFixture() throws -> RGBImage {
    let pixels: [UInt8] = [1, 2, 3, 4, 5, 6]
    return try RGBImage(width: 3, height: 2, pixels: pixels.flatMap { [$0, $0 + 10, $0 + 20] })
}

@Test func cropUsesCurrentCoordinatesAndCanBeRemovedWithoutLosingPixels() throws {
    let source = try cropFixture()
    let start = ImageRecipe(source: .storing(source))
    let crop = ImageEffect.crop(x: 1, y: 0, width: 2, height: 2)
    let clipped = try start.replacing(effects: [crop])
    #expect(try clipped.render().pixels == [2, 12, 22, 3, 13, 23, 5, 15, 25, 6, 16, 26])
    #expect(clipped.source == start.source)
    #expect(try clipped.replacing(effects: []).render() == source)
    let rotated = try start.replacing(effects: [.rotateRight, .crop(x: 0, y: 1, width: 2, height: 2), .mirror])
    let image = try rotated.render()
    #expect(image.width == 2 && image.height == 2)
    #expect(image.pixels == [2, 12, 22, 5, 15, 25, 3, 13, 23, 6, 16, 26])
    let last = try rotated.replacing(effects: rotated.effects + [.crop(x: 0, y: 1, width: 1, height: 1)])
    #expect(try last.render().pixels == [3, 13, 23])
    #expect(try last.freeze().unfreeze() == last)
    #expect(try last.flatten().render() == last.render())
    #expect(throws: MediaFailure.invalidEffect) { try clipped.replacing(effects: [.rotateRight, crop]) }
    #expect(try start.replacing(effects: [.crop(x: 0, y: 0, width: 3, height: 2)]).render() == source)
}

@Test func croppedResourceReopensFreezesAndFlattensWhilePreservingItsFullInput() throws {
    let source = try cropFixture()
    let original = "Resources/Original.bmp"
    let path = "Resources/Render.bmp"
    let input = try ImageRecipe(source: .resource(original),
                                effects: [.crop(x: 1, y: 1, width: 2, height: 1), .rotateRight])
        .resolving { _ in source.bmp() }
    let saved = try MediaAsset(.freeze, document: .image(input), path: path)
    let text = try saved.document.swiftSource()
    #expect(text.contains(".crop(x: 1, y: 1, width: 2, height: 1)") && !text.contains("base64"))
    let reopened = try MediaDocument(swiftSource: text) { $0 == original ? source.bmp() : saved.bytes }
    guard case .image(let frozen) = reopened else { Issue.record("Expected an image"); return }
    #expect(try reopened.swiftSource() == text)
    #expect(frozen.isFrozen && frozen.unfreeze() == input)
    #expect(try frozen.render().pixels == [5, 15, 25, 6, 16, 26])
    #expect(try frozen.unfreeze().replacing(effects: []).render() == source)
    let flat = try MediaAsset(.flatten, document: reopened, path: "Resources/Flat.bmp")
    #expect(flat.bytes == saved.bytes)
    #expect(try !flat.document.swiftSource().contains(".crop("))
    let small = try RGBImage(width: 1, height: 1, pixels: [1, 2, 3]).bmp()
    #expect(throws: MediaFailure.invalidEffect) {
        try MediaAsset(.importSource(small), document: .image(input), path: "Resources/New.bmp")
    }
}

@Test func invalidCropBoundsRejectImpossibleCoordinatesAndInvalidSwiftLiterals() throws {
    let source = ImageInput.storing(try cropFixture())
    for effect in [
        ImageEffect.crop(x: -1, y: 0, width: 2, height: 1),
        .crop(x: 0, y: 0, width: 0, height: 1),
        .crop(x: 0, y: 0, width: 1, height: .min),
        .crop(x: .max, y: 0, width: .max, height: 1),
        .crop(x: 0, y: .max, width: 1, height: .max),
        .crop(x: 0, y: 0, width: 4096, height: 4096),
    ] {
        #expect(throws: MediaFailure.invalidEffect) { try source.render([effect]) }
        #expect(throws: MediaFailure.invalidEffect) { try ImageInput.resource("Resources/Input.bmp").validateReference([effect]) }
    }
    let model = ImageRecipe(source: source, effects: [.crop(x: 1, y: 0, width: 2, height: 2)])
    let text = try MediaDocument.image(model).swiftSource()
    for bad in ["-1", "2", "1.0", "9223372036854775808", "0 + 1", "read()"] {
        #expect(throws: MediaFailure.self) { try MediaDocument(swiftSource: text.replacingOccurrences(of: "x: 1", with: "x: " + bad)) }
    }
}
