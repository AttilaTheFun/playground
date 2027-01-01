import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

/// A scanline from a generated lighthouse after saturation and contrast.
/// Its BGR channels contain four consecutive ASCII letters by coincidence.
private func renderedPixels() throws -> Data {
    let rgb: [UInt8] = [
        76, 71, 65, 74, 72, 66, 74, 73, 66, 75, 74, 66,
        73, 75, 65, 74, 75, 65, 74, 74, 64, 74, 72, 64,
        73, 70, 63, 73, 69, 61, 73, 67, 60, 73, 65, 59,
    ]
    return try RGBImage(width: 12, height: 1, pixels: rgb).bmp()
}

@Test func incidentalColorChannelsCanRoundTripThroughAProjectExport() throws {
    let bytes = try renderedPixels()
    let path = "Resources/Render.bmp"
    #expect(bytes.range(of: Data("AKIA".utf8)) != nil)
    let archive = try ProjectExport.zip(["Package.swift": Data("import PackageDescription".utf8), path: bytes])
    #expect(try ProjectBundle.files(in: archive)[path] == bytes)
    for name in ["App.swift", "app.wasm", "file.bin", "Sound.wav", "private.pem"] {
        #expect(throws: ProjectExportError.self) { try ProjectExport.checkForPrivateMaterial(bytes, name: name) }
    }
}

@Test func bitmapChecksRejectHeadersTrailingDataAndOtherSensitiveMarkers() throws {
    let bytes = try renderedPixels()
    var header = bytes
    header.replaceSubrange(38..<42, with: "AKIA".utf8)
    for input in [header, bytes + Data([1]), Data("AKIA".utf8), Data(bytes.dropLast())] {
        #expect(throws: ProjectExportError.self) { try ProjectExport.checkForPrivateMaterial(input, name: "Render.bmp") }
    }
    for marker in ["AKIA" + String(repeating: "0", count: 16), "AKIA1234", "/Users/", "ghp_"] {
        var picture = try RGBImage(width: 24, height: 1, pixels: Array(repeating: 0, count: 72)).bmp()
        picture.replaceSubrange(54..<90, with: bytes.suffix(36))
        picture.replaceSubrange(90..<(90 + marker.utf8.count), with: marker.utf8)
        let decoded = try RGBImage(bmp: picture)
        #expect(decoded.bmp() == picture)
        #expect(throws: ProjectExportError.self) { try ProjectExport.checkForPrivateMaterial(picture, name: "Render.bmp") }
    }
    var atEnd = bytes
    atEnd.replaceSubrange((atEnd.count - 4)..<atEnd.count, with: "AKIA".utf8)
    #expect(throws: ProjectExportError.self) { try ProjectExport.checkForPrivateMaterial(atEnd, name: "Render.bmp") }
}
