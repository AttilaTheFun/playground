import Foundation
import Testing

/// Bazel may expose the generated directory as individual file symlinks
/// in a test sandbox. Stage its declared files as ordinary files so the
/// browser's strict site-root check stays in force.
private func stageSite(from source: URL, to target: URL) throws {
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

/// Exercise the shipped web tree read-only. The checker owns the temporary
/// recording, private DevTools pipe and fresh Chromium profile.
@Test func orbitRecordReplayTouchTheaterAndGuidedFlight() throws {
    let env = ProcessInfo.processInfo.environment
    let runfiles = try #require(env["TEST_SRCDIR"])
    let workspace = try #require(env["TEST_WORKSPACE"])
    let root = URL(fileURLWithPath: runfiles).appendingPathComponent(workspace)
    let orbit = root.appendingPathComponent("Examples/Orbit")
    let site = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: site) }
    try stageSite(from: orbit.appendingPathComponent("web_site"), to: site)
    let check = Process()
    check.executableURL = root.appendingPathComponent("tools/orbit_check/orbit-check")
    check.arguments = [
        "--orbit", orbit.appendingPathComponent("orbit_headless").path,
        "--site", site.path,
        "--pilot", "--tour",
    ]
    check.standardInput = FileHandle.nullDevice
    try check.run()
    check.waitUntilExit()
    #expect(check.terminationReason == .exit)
    #expect(check.terminationStatus == 0)
}
