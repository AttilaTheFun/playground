import Foundation

/// A plain SwiftPM executable. The editor can preview the source without
/// resolving the package or executing the manifest.
public enum StarterApp {
    public static let entry = "Sources/MyApp/Counter.swift"

    public enum Failure: Error, CustomStringConvertible {
        case invalidName, exists, noTemplate
        public var description: String {
            switch self {
            case .invalidName: "Choose a folder name without slashes, quotes or a leading dot."
            case .exists: "A file or folder with that name already exists. Choose another name."
            case .noTemplate: "The Counter sample is unavailable."
            }
        }
    }

    public static func create(named input: String, in directory: URL, counter: String) throws -> URL {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard directory.isFileURL, !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 180,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains(where: { "/\\\":".contains($0) })
        else { throw Failure.invalidName }
        guard counter.contains("struct CounterScreen: View"), counter.contains("@main") else { throw Failure.noTemplate }
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.executable(name: "MyApp", targets: ["MyApp"])],
            dependencies: [.package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.68.1")],
            targets: [
                .executableTarget(name: "MyApp", dependencies: [
                    .product(name: "ShakerScene", package: "shaker")
                ])
            ]
        )

        """
        // The embedded app template also imports the portable host module.
        // Apple SwiftUI supplies everything this sample uses on its own.
        let source = counter.replacingOccurrences(of: "import Isomer\n", with: "")
        let files = FileManager.default
        let destination = directory.appendingPathComponent(name, isDirectory: true)
        guard !files.fileExists(atPath: destination.path) else { throw Failure.exists }
        let staging = directory.appendingPathComponent(".shaker-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let file = staging.appendingPathComponent(entry)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(manifest.utf8).write(to: staging.appendingPathComponent("Package.swift"), options: .withoutOverwriting)
        try Data(source.utf8).write(to: file, options: .withoutOverwriting)
        try files.moveItem(at: staging, to: destination)
        return destination
    }
}
