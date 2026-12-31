import ArgumentParser
import Foundation

@main
struct InventoryCommand: ParsableCommand {
    @Option var archive: String
    @Option var manifest: String
    @Option var output: String

    func run() throws {
        let inventory = try ReleaseInventory.check(
            archive: URL(fileURLWithPath: archive),
            manifest: String(contentsOfFile: manifest, encoding: .utf8)
        )
        try inventory.write(toFile: output, atomically: true, encoding: .utf8)
    }
}
