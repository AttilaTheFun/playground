import Foundation
import ShakerWorkspace

/// Join the Swift files of each self-contained executable for hosts that
/// accept a single source string. Keep the authored app and imports, mask
/// Xcode's previews in the same way as Run, and never execute a manifest.
@main enum Inputs {
    enum Issue: Error { case arguments, manifest, product(String) }

    static func main() throws {
        let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard let archive = paths.first, paths.count > 1 else { throw Issue.arguments }
        let files = try ProjectArchive.files(in: Data(contentsOf: archive))
        guard let source = files["Package.swift"], let manifest = PackageSummary(source: source)
        else { throw Issue.manifest }
        let candidates = files.keys.filter { $0.hasSuffix(".swift") }.sorted()
        for output in paths.dropFirst() {
            let product = output.deletingPathExtension().lastPathComponent
            guard let name = manifest.executableTargets[product], let target = manifest.targets[name],
                  target.dependencies.isEmpty, target.productsByPackage.isEmpty, target.resources.isEmpty
            else { throw Issue.product(product) }
            let members = manifest.sourcePaths(for: product, in: candidates)
            let contents = try members.map { path in
                guard let bytes = files[path], let text = String(data: bytes, encoding: .utf8)
                else { throw Issue.product(product) }
                return try ProjectPreview.application(text)
            }
            guard contents.filter({ ProjectPreview.entry(in: $0) == .app }).count == 1
            else { throw Issue.product(product) }
            // A one-file FTLS input has only one import section. Move each
            // file's leading imports there, leaving conditional blocks intact.
            var imports = [Substring]()
            var body = [Substring]()
            for text in contents {
                var header = true
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    if header && line.hasPrefix("import ") {
                        if !imports.contains(line) { imports.append(line) }
                    } else {
                        if !line.isEmpty && !line.hasPrefix("//") { header = false }
                        body.append(line)
                    }
                }
            }
            try Data((imports + body).joined(separator: "\n").utf8).write(to: output)
        }
    }
}
