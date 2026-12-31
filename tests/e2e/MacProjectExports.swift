import Foundation
import ShakerWorkspace

// Compiled with the two production export files by mac_project_exports.sh.
// No manifest execution, package resolution, app launch or signing identity.
@main enum MacProjectExports {
    static func main() {
        guard CommandLine.arguments.count == 2, !CommandLine.arguments[1].isEmpty else {
            FileHandle.standardError.write(Data("Usage: export <working-directory>\n".utf8))
            exit(64)
        }
        do {
            let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let entry = root.appendingPathComponent("Postcard.swift")
            let source = """
            import SwiftUI
            import Isomer

            @main struct Postcard: App {
                var body: some Scene {
                    WindowGroup { Text("A paper bird greets the sunrise") }
                }
            }

            #Preview("Sunset") { Text("The evening preview stays in the editor") }
            """
            try Data(source.utf8).write(to: entry, options: .withoutOverwriting)
            let input = try ProjectExportInput(package: nil, project: ProjectFile(opening: entry),
                                               product: "", hasUnsavedChanges: false, source: source)
            for iphone in [false, true] {
                let artifact = try ProjectExportApple.build(source: input.appleApplication(),
                                                            name: "Dawn Postcard", iphone: iphone)
                try input.validate()
                let output = root.appendingPathComponent(iphone ? "Postcard.ipa" : "Postcard.dmg")
                try artifact.write(to: output, options: .withoutOverwriting)
                print("Built \(output.lastPathComponent) (\(artifact.count) bytes)")
            }
            try checkCompanion(in: root)
        } catch {
            FileHandle.standardError.write(Data("Apple export failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    // Duplicate private names fail if a build merges files. Nested names
    // must not collide or become swiftc options or module names.
    private static func checkCompanion(in root: URL) throws {
        let path = "Sources/Postcard/Views/-Greeting.swift"
        let header = "Sources/Postcard/Headers/-Greeting.swift"
        let greeting = """
        import SwiftUI
        private let title = "Good morning from the saved companion"
        struct Greeting: View { var body: some View { Text(title + footer()) } }
        #Preview { Text("Only in the companion preview") }
        """
        let folder = try ExampleLibrary.create([
            "Package.swift": """
            import PackageDescription
            let package = Package(name: "Postcard", targets: [.executableTarget(name: "Postcard")])
            """,
            "Sources/Postcard/App.swift": """
            import SwiftUI
            private let title = "Postcard"
            @main struct Postcard: App { var body: some Scene { WindowGroup { Greeting() } } }
            """,
            path: greeting,
            header: """
            private let title = " - Another file with the same name"
            func footer() -> String { title }
            """
        ], at: root.appendingPathComponent("Postcard"))
        guard let package = try SwiftPackageFolder(opening: folder) else { throw ProjectExportError.changed }
        let program = try ProjectExportInput.savedProduct(package: package, project: package.open(path),
                                                         product: "Postcard", hasUnsavedChanges: false, source: greeting)
        let ipa = try ProjectExportApple.build(program: program, name: "Postcard", iphone: true)
        try program.validate()
        guard ipa.range(of: Data("Good morning from the saved companion".utf8)) != nil,
              ipa.range(of: Data("Another file with the same name".utf8)) != nil,
              ipa.range(of: Data("Only in the companion preview".utf8)) == nil else { throw ProjectExportError.changed }
        print("PASS three-file IPA with duplicate basenames, private names and companion preview excluded.")
        let broken = "func footer() -> String { missingFooter }"
        try Data(broken.utf8).write(to: folder.appendingPathComponent(header))
        let edited = try ProjectExportInput.savedProduct(package: package, project: package.open(header),
                                                        product: "Postcard", hasUnsavedChanges: false, source: broken)
        do {
            _ = try ProjectExportApple.build(program: edited, name: "Postcard", iphone: true)
            throw ProjectExportError.changed
        } catch let error as ProjectExportTool.Problem {
            guard error.message.contains(header + ":1:"), error.message.contains("missingFooter") else { throw error }
        }
        print("PASS compiler error names the correct nested Swift file.")
    }
}
