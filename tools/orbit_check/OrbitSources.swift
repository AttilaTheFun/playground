import Foundation
import ShakerWorkspace

/// Expose the same game sources in Shaker, the browser and the downloaded ZIP.
/// An external SwiftPM build can resolve the exact framework used by Shaker.
@main
struct OrbitSources {
    enum Failure: Error { case unexpectedPath(String), missingSource }

    static func main() throws {
        var inputs = CommandLine.arguments.dropFirst(2)
        let standalone = inputs.first == "--standalone"
        if standalone { inputs = inputs.dropFirst() }
        var sources: [String: String] = [
            "Package.swift": package(named: standalone ? "Orbit" : "Examples") + "\n",
        ]
        for input in inputs {
            let path: String
            if input.hasPrefix("Examples/Orbit/"), input.hasSuffix(".swift") {
                path = String(input.dropFirst("Examples/".count))
            } else if input == "LICENSE" || input == "Examples/Orbit/OrbitCredits.txt" {
                path = URL(fileURLWithPath: input).lastPathComponent
            } else {
                throw Failure.unexpectedPath(input)
            }
            guard !path.contains(".."), sources[path] == nil else { throw Failure.unexpectedPath(input) }
            sources[path] = try String(contentsOfFile: input, encoding: .utf8)
        }
        for required in [
            "Orbit/Abilities/Gravity.swift", "Orbit/OrbitApp.swift", "Orbit/OrbitCommandLine.swift",
            "Orbit/Abilities/OpeningSettings.swift",
            "LICENSE", "OrbitCredits.txt",
        ] where sources[required]?.isEmpty != false { throw Failure.missingSource }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sources)
        guard data.count < 2_000_000 else { throw Failure.missingSource }
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }

    static func package(named name: String) -> String {
        """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.executable(name: "Orbit", targets: ["Orbit"])],
            dependencies: [
                .package(url: "\(OrbitExample.shakerURL)", revision: "\(OrbitExample.shakerRevision)"),
            ],
            targets: [
                .executableTarget(
                    name: "Orbit",
                    dependencies: [
                        .product(name: "ShakerWorld", package: "shaker"),
                        .product(name: "ShakerGeometry", package: "shaker"),
                        .product(name: "ShakerScene", package: "shaker"),
                    ],
                    path: "Orbit")
            ]
        )
        """
    }
}
