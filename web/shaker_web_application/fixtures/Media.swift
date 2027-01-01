import Foundation

/// Create a deterministic ZIP for the browser test using Shaker's own writer.
/// Compile this alongside ShakerMedia and the two standalone export sources.
@main enum MediaFixture {
    static func main() throws {
        let picture = "Sources/Studio/Resources/Tile.bmp"
        let sound = "Resources/Studio/Tap.wav"
        let manifest = """
        import PackageDescription
        let package = Package(name: "Snapshots", products: [.library(name: "Studio", targets: ["Studio"])],
            dependencies: [.package(path: "../Shaker")],
            targets: [
                .target(name: "Studio", dependencies: [
                    .product(name: "ShakerEditor", package: "Shaker"),
                    .product(name: "ShakerMedia", package: "Shaker")
                ], resources: [.copy("Resources")])
            ])
        """
        let editors = """
        import ShakerEditorDescription
        let editors = EditorConfiguration(editors: [.image, .audio], navigator: .content)
        """
        let image = MediaDocument.image(ImageRecipe(source: .resource(picture)))
        let audio = MediaDocument.audio(AudioRecipe(source: .resource(sound)))
        let files = [
            "Package.swift": Data(manifest.utf8),
            "Editor.swift": Data(editors.utf8),
            "Sources/Studio/Mosaic.swift": Data(try image.swiftSource().utf8),
            "Sources/Studio/Signal.swift": Data(try audio.swiftSource().utf8),
            picture: try ImageInput.gradient(width: 80, height: 52, first: 0x009688, last: 0xD47C14).render([]).bmp(),
            sound: try AudioInput.tone(frequency: 330, duration: 0.25, wave: .triangle).render([]).wav(),
        ]
        FileHandle.standardOutput.write(try ProjectExport.zip(files))
    }
}
