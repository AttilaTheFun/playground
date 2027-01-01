import Foundation
import ShakerMedia

/// Each template is an ordinary package that can be moved out of Shaker.
/// Only SwiftPM's own manifest participates in an external build.
public enum ProjectTemplate: String, CaseIterable, Sendable {
    case app = "SwiftUI App"
    case library = "Library"
    case console = "Command Line Tool"
    case toolkit = "App, Library and Command Line Tool"
    case workshop = "Design Workshop"
    case album = "Creative Album"
    case albumWithSource = "Creative Album with Swift Source"
    case deck = "Slide Deck"
    case document = "Document"
    case spreadsheet = "Spreadsheet"

    /// The app stamp and desktop host have one version. A release must
    /// request that exact tag, even if an earlier draft was superseded.
    /// Unstamped source checkouts have a .0 line, not a published tag.
    public static let buildVersion = "0.77.0"

    static var shakerDependency: String {
        let rule = buildVersion.hasSuffix(".0") ? "from" : "exact"
        return #".package(url: "https://github.com/AttilaTheFun/shaker.git", \#(rule): "\#(buildVersion)")"#
    }

    public static let editor = """
    import ShakerEditorDescription

    let editors = EditorConfiguration(
        editors: [.source, .studio, .image, .audio, .deck, .document, .spreadsheet, .circuit, .fabrication],
        navigator: .files
    )

    """

    public var subtitle: String {
        switch self {
        case .app: "An editable view and a SwiftUI preview."
        case .library: "A library with a resource and a test."
        case .console: "An interactive program that reads a line of text."
        case .workshop: "Lay out an indicator board and model a mounting plate in millimetres."
        case .document: "Write and format pages, open Word documents and export to Word or PDF."
        case .spreadsheet: "Work with formulas, tables and Excel, CSV or TSV files."
        case .deck: "Design and present slides, open PowerPoint files and export to PowerPoint or PDF."
        case .album: "Edit images, sounds and a 3D model in a visual workspace."
        case .albumWithSource: "Switch between visual tools and the Swift behind each document."
        case .toolkit: "An app and a command that share a library and its resources."
        }
    }

    private static func officeFiles(named name: String, module: String, editor: String,
                                    file: String, model: MediaDocument) throws -> [String: Data] {
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.library(name: "\(module)", targets: ["\(module)"])],
            dependencies: [\(shakerDependency)],
            targets: [
                .target(name: "\(module)", dependencies: [
                    .product(name: "ShakerEditor", package: "shaker"),
                    .product(name: "ShakerMedia", package: "shaker"),
                ], path: ".", exclude: ["Editor.swift"], sources: ["Sources/\(module)"],
                   resources: [.copy("Resources/\(module)")])
            ]
        )

        """
        let editors = """
        import ShakerEditorDescription

        let editors = EditorConfiguration(editors: [.\(editor)], navigator: .content)

        """
        return [
            "Package.swift": Data(manifest.utf8),
            "Editor.swift": Data(editors.utf8),
            "Sources/\(module)/\(file).swift": Data(try model.swiftSource().utf8),
            "Resources/\(module)/Credits.txt": Data("\(file) — an original Shaker example.\n".utf8),
        ]
    }

    /// Editing the designs does not run a compiler or download the library.
    /// SwiftPM resolves the published authoring APIs for independent builds.
    private static func workshopFiles(named name: String) -> [String: Data] {
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.library(name: "Designs", targets: ["Designs"])],
            dependencies: [
                \(shakerDependency),
            ],
            targets: [
                .target(name: "Designs", dependencies: [
                    .product(name: "ShakerEditor", package: "shaker"),
                    .product(name: "ShakerMedia", package: "shaker"),
                ]),
                .testTarget(name: "DesignTests", dependencies: ["Designs"], path: "Tests/Designs"),
            ]
        )

        """
        let editors = """
        import ShakerEditorDescription

        let editors = EditorConfiguration(
            editors: [.circuit, .fabrication, .source],
            navigator: .content
        )

        """
        let checks = """
        import Testing
        @testable import Designs

        @Test func defaultDimensions() {
            let plate = MountingPlate()
            #expect(plate.width > 2 * plate.holeInset + plate.holeDiameter)
            #expect(plate.height > 2 * plate.holeInset + plate.holeDiameter)
            let board = IndicatorBoard()
            #expect(board.j1X < board.width && board.j1Y < board.height)
        }

        """
        return [
            "Package.swift": Data(manifest.utf8),
            "Editor.swift": Data(editors.utf8),
            "Sources/Designs/SignalIndicator.swift": Data(CircuitDesign.sampleDeclaration.utf8),
            "Sources/Designs/MountingPlate.swift": Data(FabricationDesign.sampleDeclaration.utf8),
            "Tests/Designs/DesignTests.swift": Data(checks.utf8),
        ]
    }

    public enum Failure: LocalizedError {
        case invalidName
        public var errorDescription: String? {
            "Choose a short project name without quotes, slashes, colons, line breaks or a leading dot."
        }
    }

    public func files(named raw: String) throws -> [String: Data] {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 180,
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !name.utf8.contains(where: { [34, 47, 58, 92].contains($0) })
        else { throw Failure.invalidName }
        if self == .workshop { return Self.workshopFiles(named: name) }
        if self == .deck {
            return try Self.officeFiles(named: name, module: "Slides", editor: "deck",
                                        file: "Presentation", model: .deck(.starter))
        }
        if self == .document {
            return try Self.officeFiles(named: name, module: "Writing", editor: "document",
                                        file: "Letter", model: .document(.starter))
        }
        if self == .spreadsheet {
            return try Self.officeFiles(named: name, module: "Sheets", editor: "spreadsheet",
                                        file: "Workbook", model: .spreadsheet(.starter))
        }
        if self == .album || self == .albumWithSource {
            return try (self == .album ? CreativeTemplate.contentOnly : .full).files(named: name)
        }
        var result: [String: String] = ["Editor.swift": Self.editor]
        let hasLibrary = self == .library || self == .toolkit
        let hasApp = self == .app || self == .toolkit
        let hasCLI = self == .console || self == .toolkit
        var products = [String]()
        var targets = [String]()
        let dependency = hasLibrary ? ", dependencies: [\"ProjectLibrary\"]" : ""
        let imports = hasLibrary ? "import ProjectLibrary\n" : ""
        if hasApp {
            products.append(#".executable(name: "MyApp", targets: ["MyApp"])"#)
            targets.append(".executableTarget(name: \"MyApp\"\(dependency))")
            let text = hasLibrary ? "Greeting.message" : "\"Hello, world!\""
            result["Sources/MyApp/App.swift"] = """
            \(imports)import SwiftUI

            @main
            struct MyApp: App {
                var body: some Scene {
                    WindowGroup { ContentView() }
                }
            }

            struct ContentView: View {
                var body: some View {
                    Text(\(text))
                        .padding()
                }
            }

            #Preview {
                ContentView()
            }

            """
        }
        if hasCLI {
            products.append(#".executable(name: "MyCLI", targets: ["MyCLI"])"#)
            targets.append(".executableTarget(name: \"MyCLI\"\(dependency))")
            let message = hasLibrary ? "Greeting.message" : "\"Hello\""
            result["Sources/MyCLI/main.swift"] = """
            \(imports)print("Enter your name")
            if let name = readLine() {
                print(\(message) + ", " + name + "!")
            }

            """
        }
        if hasLibrary {
            products.append(#".library(name: "ProjectLibrary", targets: ["ProjectLibrary"])"#)
            let exclude = (["Editor.swift", "Tests"] + (self == .toolkit ? ["Sources/MyApp", "Sources/MyCLI"] : []))
                .map { "\"\($0)\"" }.joined(separator: ", ")
            targets.append("""
            .target(
                        name: "ProjectLibrary", path: ".",
                        exclude: [\(exclude)],
                        sources: ["Sources/ProjectLibrary"],
                        resources: [.copy("Resources/ProjectLibrary")])
            """)
            targets.append(#".testTarget(name: "ProjectLibraryTests", dependencies: ["ProjectLibrary"], path: "Tests/ProjectLibrary")"#)
            result["Resources/ProjectLibrary/Message.txt"] = "Hello"
            result["Sources/ProjectLibrary/Greeting.swift"] = """
            import Foundation

            public enum Greeting {
                public static var message: String {
                    guard let url = Bundle.module.url(forResource: "Message", withExtension: "txt", subdirectory: "ProjectLibrary"),
                          let message = try? String(contentsOf: url, encoding: .utf8) else { return "Welcome" }
                    return message
                }
            }

            """
            result["Tests/ProjectLibrary/GreetingTests.swift"] = """
            import Testing
            @testable import ProjectLibrary

            @Test func greetingUsesTheBundledMessage() {
                #expect(Greeting.message == "Hello")
            }

            """
        }
        result["Package.swift"] = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [
                \(products.joined(separator: ",\n        "))
            ],
            targets: [
                \(targets.joined(separator: ",\n        "))
            ]
        )

        """
        return result.mapValues { Data($0.utf8) }
    }
}
