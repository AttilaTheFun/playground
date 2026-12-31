import Foundation
import Testing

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
