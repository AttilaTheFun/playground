import Foundation
import ShakerWorkspace

/// Compile the package the user receives. No project code or manifest runs
/// during installation. Keep module boundaries and every authored @main.
@main enum InstalledSources {
    enum Failure: Error { case arguments, installation, missing(String), changedMembership }

    static func main() throws {
        let arguments = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard let archive = arguments.first, arguments.count > 1 else { throw Failure.arguments }
        let manager = FileManager.default
        let home = manager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: home) }
        guard let root = try ProjectBundle.installOnce(in: home, archive: { try Data(contentsOf: archive) }),
              let folder = try SwiftPackageFolder(opening: root, includingResources: true),
              let manifest = folder.summary else { throw Failure.installation }
        var sources = [String: Data]()
        for product in manifest.executables {
            guard let path = folder.openingSource(for: product) else { throw Failure.missing(product) }
            let program = try ProjectProgram(package: folder, product: product, file: folder.open(path))
            guard try program.output() == .application else { throw Failure.missing(product) }
            sources.merge(program.sources) { first, _ in first }
        }
        for output in arguments.dropFirst() {
            let path = "Sources/" + output.deletingLastPathComponent().lastPathComponent + "/" + output.lastPathComponent
            guard let data = sources.removeValue(forKey: path), let text = String(data: data, encoding: .utf8)
            else { throw Failure.missing(path) }
            try ProjectPreview.application(text).write(to: output, atomically: false, encoding: .utf8)
        }
        guard sources.isEmpty else { throw Failure.changedMembership }
    }
}
