import Foundation
import ShakerMedia

/// An ordinary SwiftPM library with user-owned models, media and tests.
public enum CreativeTemplate: CaseIterable, Sendable {
    case full, contentOnly

    /// Only these exact supporting sources are known to defer all media
    /// selection to the recipes. A modified helper needs a human review.
    static let support = [
        "Sources/AlbumModels/Torus.swift": Data(model.utf8),
        "Sources/CreativeAlbum/SunRing.swift": Data(ring.utf8),
        "Sources/CreativeAlbum/AlbumResources.swift": Data(resources.utf8),
        "Tests/CreativeAlbum/AlbumTests.swift": Data(tests.utf8),
    ]

    func files(named name: String, package: String = "shaker", path: String? = nil) throws -> [String: Data] {
        let manifest = Self.manifest(name: name, package: package, path: path)
        let media = "Sources/CreativeAlbum/"
        let sky = "Resources/CreativeAlbum/Daybreak.bmp"
        let sound = "Resources/CreativeAlbum/Chime.wav"
        let image = ImageRecipe(source: .resource(sky), effects: [.saturation(1.1)])
        let audio = AudioRecipe(source: .resource(sound), effects: [.gain(0.8), .fadeOut(0.55)])
        return Self.support.merging([
            "Package.swift": Data(manifest.utf8),
            "Editor.swift": Data(editor.utf8),
            media + "Daybreak.swift": Data(try MediaDocument.image(image).swiftSource().utf8),
            media + "Chime.swift": Data(try MediaDocument.audio(audio).swiftSource().utf8),
            sky: try Self.daybreak().bmp(),
            sound: try AudioInput.tone(frequency: 660, duration: 0.65, wave: .sine).render([]).wav(),
        ]) { _, value in value }
    }

    private var editor: String {
        """
        import ShakerEditorDescription

        let editors = EditorConfiguration(
            editors: [\(self == .full ? ".source, " : "").image, .audio, .deck, .document, .spreadsheet, .studio],
            navigator: .content
        )

        """
    }

    private static func manifest(name: String, package: String, path: String?) -> String {
        let dependency = path.map { ".package(path: \"\($0)\")" } ?? ProjectTemplate.shakerDependency
        return """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [
                .library(name: "CreativeAlbum", targets: ["CreativeAlbum", "AlbumModels"]),
            ],
            dependencies: [\(dependency)],
            targets: [
                .target(name: "AlbumModels", dependencies: [
                    .product(name: "ShakerEditor", package: "\(package)"),
                ]),
                .target(name: "CreativeAlbum", dependencies: [
                    "AlbumModels",
                    .product(name: "ShakerEditor", package: "\(package)"),
                    .product(name: "ShakerMedia", package: "\(package)"),
                ], path: ".", exclude: ["Editor.swift", "Sources/AlbumModels", "Tests"],
                   sources: ["Sources/CreativeAlbum"],
                   resources: [.copy("Resources/CreativeAlbum")]),
                .testTarget(name: "CreativeAlbumTests", dependencies: [
                    "CreativeAlbum", "AlbumModels",
                    .product(name: "ShakerEditor", package: "\(package)"),
                    .product(name: "ShakerEditorDescription", package: "\(package)"),
                    .product(name: "ShakerMedia", package: "\(package)"),
                ], path: "Tests/CreativeAlbum"),
            ]
        )

        """
    }

    private static let model = """
    import ShakerEditor

    /// The inspector and 3D Studio share these defaults. A Sun Ring override
    /// stays in effect until you choose Reset for that property in the inspector.
    @Editable
    public struct Torus {
        // The ring radius reaches the centre of the tube. Increase the tube
        // radius to make the band thicker. Wireframe shows the segments.
        @Editable("Ring radius (m)", range: 0.3...1.4) public var radius: Double = 0.6
        @Editable("Tube radius (m)", range: 0.03...0.25) public var tube: Double = 0.14
        @Editable("Segments around ring", range: 8...128) public var segments: Int = 64
        @Editable("Sides around tube", range: 6...48) public var sides: Int = 24

        // A quarter turn is about 1.57 radians. A scale of 1 keeps the original size.
        @Editable("Horizontal position (m)", range: -2...2) public var x: Double = 0.0
        @Editable("Height (m)", range: -2...2) public var y: Double = 0.0
        @Editable("Depth (m)", range: -2...2) public var z: Double = 0.0
        @Editable("Tilt around X (rad)", range: -3.14...3.14) public var rotationX: Double = 0.85
        @Editable("Turn around Y (rad)", range: -3.14...3.14) public var rotationY: Double = 0.0
        @Editable("Roll around Z (rad)", range: -3.14...3.14) public var rotationZ: Double = 0.0
        @Editable("Overall scale (×)", range: 0.5...1.5) public var scale: Double = 1.0

        // Mix the three colour channels. Lower roughness gives a glossier surface.
        @Editable("Red (0–1)", range: 0...1) public var red: Double = 0.96
        @Editable("Green (0–1)", range: 0...1) public var green: Double = 0.43
        @Editable("Blue (0–1)", range: 0...1) public var blue: Double = 0.12
        @Editable("Metallic finish", range: 0...1) public var metallic: Double = 0.65
        @Editable("Surface roughness", range: 0...1) public var roughness: Double = 0.24
    }

    """

    private static let ring = """
    import AlbumModels
    import ShakerEditor

    #Editor("Sun Ring") {
        // Change the radius here to resize this ring alone.
        Torus(radius: 0.72)
    }

    """

    private static let resources = #"""
    import Foundation
    import ShakerMedia

    /// Resolve direct resources using the bundle created by SwiftPM.
    public enum AlbumResources {
        public static func read(_ path: String) throws -> Data {
            let prefix = "Resources/CreativeAlbum/"
            let name = String(path.dropFirst(prefix.count))
            guard path.hasPrefix(prefix), !name.isEmpty, !name.hasPrefix("."),
                  !name.contains("/"), !name.contains("\\"),
                  let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "CreativeAlbum")
            else { throw MediaFailure.missingResource }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: MediaDocument.resourceByteLimit + 1) ?? Data()
            guard data.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
            return data
        }
    }

    """#

    private static let tests = #"""
    import AlbumModels
    import CreativeAlbum
    import Foundation
    import ShakerEditor
    import ShakerEditorDescription
    import ShakerMedia
    import Testing

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func editorConfigurationLoads() throws {
        let configuration = try EditorConfiguration(manifest: source("Editor.swift"))
        #expect(configuration.editors.contains(.image))
        #expect(configuration.editors.contains(.audio))
        #expect(configuration.editors.contains(.studio))
    }

    @Test func aRingCanOverrideOneProperty() throws {
        let field = try #require(Torus.editableFields.first { $0.name == "tube" }
            as? EditableProperty<Torus, Double>)
        let ring = Torus(radius: 0.8)
        #expect(ring.radius == 0.8)
        #expect(ring[keyPath: field.keyPath] == field.defaultValue)
        #expect(field.label?.isEmpty == false)
        #expect(field.range?.contains(field.defaultValue) == true)
        #expect(ring.tube < ring.radius)
    }

    @Test func originalMediaRendersFromTheBundle() throws {
        let image = try MediaDocument(swiftSource: source("Sources/CreativeAlbum/Daybreak.swift"),
                                      resolving: AlbumResources.read)
        let audio = try MediaDocument(swiftSource: source("Sources/CreativeAlbum/Chime.swift"),
                                      resolving: AlbumResources.read)
        guard case .image(let scene) = image, case .audio(let sound) = audio else {
            Issue.record("Expected an image and a sound")
            return
        }
        #expect(try scene.render().width > 0)
        #expect(try sound.render().frameCount > 0)
    }

    """#

    /// Original sunrise over a layered ridgeline. Stored once as a portable
    /// BMP so imports, effects and freeze all work in a fresh package.
    private static func daybreak() throws -> RGBImage {
        let width = 360, height = 216
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let t = min(1, Double(y) / 143)
                let u = Double(x)
                var color = SIMD3<Double>(52, 43, 103) * (1 - t) + SIMD3<Double>(252, 154, 113) * t
                let distance = hypot(u - 222, Double(y) - 106)
                let glow = max(0, 1 - distance / 95)
                color += SIMD3<Double>(57, 62, 14) * glow
                if distance <= 36 { color = SIMD3(255, 237, 171) }
                if Double(y) > 136 + 12 * sin(u * 0.042) + 5 * cos(u * 0.12) { color = SIMD3(139, 80, 131) }
                if Double(y) > 151 + 17 * sin(u * 0.025 + 2) + 4 * cos(u * 0.068) { color = SIMD3(75, 55, 114) }
                if Double(y) > 179 + 22 * sin(u * 0.015 - 1.3) + 7 * cos(u * 0.053) { color = SIMD3(29, 31, 70) }
                for channel in 0...2 { pixels.append(UInt8(clamping: Int(color[channel].rounded()))) }
            }
        }
        return try RGBImage(width: width, height: height, pixels: pixels)
    }
}
