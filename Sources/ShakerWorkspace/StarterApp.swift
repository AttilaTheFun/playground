import Foundation

/// A plain SwiftPM executable. The editor can preview the source without
/// resolving the package or executing the manifest.
public enum StarterApp {
    public static let entry = "Sources/MyApp/Counter.swift"

    public enum Failure: Error, CustomStringConvertible, LocalizedError {
        public var errorDescription: String? { description }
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
        guard counter.contains("struct CounterScreen: View"), counter.contains("@main") else { throw Failure.noTemplate }
        let source = counter.replacingOccurrences(of: "import Isomer\n", with: "")
        return try publish(named: input, in: directory, entry: entry, source: source)
    }

    public static let appEntry = "Sources/MyApp/main.swift"

    public static func create(named input: String, in directory: URL) throws -> URL {
        try publish(named: input, in: directory, entry: appEntry, source: """
        import SwiftUI

        @main
        struct MyApp: App {
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }

        struct ContentView: View {
            var body: some View {
                Text("Hello, world!")
                    .padding()
            }
        }

        #Preview {
            ContentView()
        }

        """)
    }

    private static func publish(named input: String, in directory: URL, entry: String, source: String) throws -> URL {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard directory.isFileURL, !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 180,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains(where: { "/\\\":".contains($0) })
        else { throw Failure.invalidName }
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [.macOS(.v14), .iOS(.v17)],
            products: [.executable(name: "MyApp", targets: ["MyApp"])],
            dependencies: [.package(url: "\(OrbitExample.shakerURL)", revision: "\(OrbitExample.shakerRevision)")],
            targets: [
                .executableTarget(name: "MyApp", dependencies: [
                    .product(name: "ShakerScene", package: "shaker")
                ])
            ]
        )

        """
        let destination = directory.appendingPathComponent(name, isDirectory: true)
        do {
            return try ExampleLibrary.create(["Package.swift": manifest, entry: source], at: destination)
        } catch CocoaError.fileWriteFileExists {
            throw Failure.exists
        }
    }
}
