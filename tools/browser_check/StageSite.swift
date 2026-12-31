import Foundation
import Testing

/// Bazel may expose the generated directory as individual file symlinks
/// in a test sandbox. Stage its declared files as ordinary files so the
/// browser's strict site-root check stays in force.
func stageSite(from source: URL, to target: URL) throws {
    let files = FileManager.default
    try files.createDirectory(at: target, withIntermediateDirectories: false)
    for name in try files.contentsOfDirectory(atPath: source.path) {
        let entry = source.appendingPathComponent(name)
        let destination = target.appendingPathComponent(name)
        if try files.attributesOfItem(atPath: entry.path)[.type] as? FileAttributeType == .typeDirectory {
            try stageSite(from: entry, to: destination)
        } else {
            let asset = entry.resolvingSymlinksInPath()
            try #require(try asset.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
            try files.copyItem(at: asset, to: destination)
        }
    }
}
