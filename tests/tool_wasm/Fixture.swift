import Foundation
import ShakerMedia

/// Generate the consumer sources. The real CLI performs the packaging.
@main struct PackageToolFixture {
    private enum Failure: Error { case usage }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else { throw Failure.usage }
        let editor = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let destination = URL(fileURLWithPath: arguments[2])
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription
        let package = Package(
            name: "Palette",
            platforms: [.macOS(.v13), .iOS(.v16)],
            products: [.library(name: "Palette", targets: ["Palette"])],
            dependencies: [.package(name: "Shaker", path: "../shaker")],
            targets: [.target(name: "Palette", dependencies: [
                .product(name: "ShakerEditor", package: "Shaker"),
                .product(name: "ShakerMedia", package: "Shaker")
            ])]
        )
        """
        let gradient = ImageInput.gradient(width: 48, height: 32, first: 0xff0000, last: 0x0000ff)
        let recipe = MediaDocument.image(ImageRecipe(source: gradient, effects: [.mirror]))
        let source = Data(try recipe.swiftSource().utf8)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let sources = destination.appendingPathComponent("Sources/Palette")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: destination.appendingPathComponent("Package.swift"), options: .withoutOverwriting)
        try editor.write(to: destination.appendingPathComponent("Editor.swift"), options: .withoutOverwriting)
        try source.write(to: sources.appendingPathComponent("Sunset.swift"), options: .withoutOverwriting)
    }
}
