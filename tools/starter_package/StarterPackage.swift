import Foundation
import ShakerWorkspace

/// Bundle the same package developers open in a checkout. No source
/// rewriting or evaluation of the package or editor manifests.
@main struct StarterPackage {
    enum Failure: Error { case invalidPackage, invalidSource(String) }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else { throw Failure.invalidPackage }
        var entries = [String: Data]()
        for source in arguments.dropFirst(2) {
            guard source.hasPrefix("Examples/") else { throw Failure.invalidSource(source) }
            let path = String(source.dropFirst("Examples/".count))
            guard entries[path] == nil else { throw Failure.invalidSource(source) }
            entries[path] = try Data(contentsOf: URL(fileURLWithPath: source))
        }
        guard let manifest = entries["Package.swift"], entries["Editor.swift"] != nil,
              let package = PackageSummary(source: manifest), !package.products.isEmpty,
              package.products.allSatisfy({ !package.sourcePaths(for: $0.name, in: Array(entries.keys)).isEmpty })
        else { throw Failure.invalidPackage }
        let archive = try ProjectExport.zip(entries)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard try ProjectBundle.installOnce(in: folder, archive: { archive }) != nil
        else { throw Failure.invalidPackage }
        try archive.write(to: URL(fileURLWithPath: arguments[1]))
    }
}
