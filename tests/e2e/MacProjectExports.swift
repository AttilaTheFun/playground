import Foundation
import ShakerWorkspace

// Compiled with the two production export files by mac_project_exports.sh.
// No manifest, package resolution, app launch or signing identity involved.
@main enum MacProjectExports {
    static func main() {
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
        } catch {
            FileHandle.standardError.write(Data("Apple export failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
