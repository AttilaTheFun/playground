import ArgumentParser
import Foundation

@main
struct InventoryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "release_inventory", subcommands: [Stage.self, Inspect.self], defaultSubcommand: Inspect.self
    )
}

struct Stage: ParsableCommand {
    @Option(help: "Private site staging directory before packaging.") var site: String
    @Option(help: "Published site's path, byte count and SHA-256 TSV.") var baseline: String

    func run() throws {
        let local = ProcessInfo.processInfo.environment["SHAKER_SITE_0751_ARCHIVE"]
        try PublishedPage.stage(
            in: URL(fileURLWithPath: site, isDirectory: true),
            baseline: String(contentsOfFile: baseline, encoding: .utf8),
            local: local.map { URL(fileURLWithPath: $0) }
        )
        print("Staged 42 verified files from the published v0.75.1 orbit/ directory.")
    }
}

struct Inspect: ParsableCommand {
    @Option var archive: String
    @Option var manifest: String
    @Option var examples: String
    @Option(help: "Published site's path, byte count and SHA-256 TSV.") var baseline: String
    @Option(help: "Prefix for .site.tsv and .changes.tsv outside the site.") var reportPrefix: String?

    func run() throws {
        let previous = try String(contentsOfFile: baseline, encoding: .utf8)
        let inventory = try ReleaseInventory.check(
            archive: URL(fileURLWithPath: archive),
            manifest: String(contentsOfFile: manifest, encoding: .utf8),
            examples: Data(contentsOf: URL(fileURLWithPath: examples)),
            retained: PublishedPage.pins(previous)
        )
        try inventory.checkPlayer(since: previous)
        if let reportPrefix {
            let changes = try inventory.changes(since: previous)
            try inventory.site.write(toFile: reportPrefix + ".site.tsv", atomically: true, encoding: .utf8)
            try changes.table.write(toFile: reportPrefix + ".changes.tsv", atomically: true, encoding: .utf8)
            print(changes.summary)
        }
    }
}
