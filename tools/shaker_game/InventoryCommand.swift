import ArgumentParser
import Foundation

@main
struct InventoryCommand: ParsableCommand {
    @Option var archive: String
    @Option var manifest: String
    @Option var output: String
    @Option(help: "Published site's path, byte count and SHA-256 TSV.") var baseline: String?
    @Option(help: "Prefix for .site.tsv and .changes.tsv outside the site.") var reportPrefix: String?

    func run() throws {
        guard (baseline == nil) == (reportPrefix == nil) else {
            throw ValidationError("Use --baseline and --report-prefix together.")
        }
        let inventory = try ReleaseInventory.check(
            archive: URL(fileURLWithPath: archive),
            manifest: String(contentsOfFile: manifest, encoding: .utf8)
        )
        if let baseline, let reportPrefix {
            let changes = try inventory.changes(since: String(contentsOfFile: baseline, encoding: .utf8))
            try inventory.site.write(toFile: reportPrefix + ".site.tsv", atomically: true, encoding: .utf8)
            try changes.table.write(toFile: reportPrefix + ".changes.tsv", atomically: true, encoding: .utf8)
            print(changes.summary)
        }
        try inventory.orbit.write(toFile: output, atomically: true, encoding: .utf8)
    }
}
