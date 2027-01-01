import ArgumentParser
import Foundation
#if os(macOS)
import ShakerMacDriver
#endif

@main
struct SignedCheck: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signed-check", abstract: "Check Shaker's Mac package in the release job's juicebox.")

    @Flag(help: "On Linux, verify juicebox has ended.") var ended = false
    @Flag(help: "Exercise the editor before signing.") var preflight = false
    @Flag(name: .customLong("require-ax"), help: "Fail if Juicebox cannot drive the app through Accessibility.")
    var requireAX = false
    @Option(help: "The Shaker Mac zip.") var zip: String?
    @Option(help: "The signed disk image.") var image: String?
    @Option(help: "The expected release version.") var version: String?
    @Option(help: "The two projects' Swift source template.") var fixture: String?

    func run() throws {
        #if os(macOS)
        guard !ended else { throw ValidationError("--ended is for the outer Linux job") }
        let files = FileManager.default
        try Juicebox.require(macOS: true, marker: files.fileExists(atPath: "/Volumes/SystemRoot/proc/self"),
                             environment: ProcessInfo.processInfo.environment)
        guard let zip, let fixture else { throw ValidationError("Supply --zip and --fixture") }
        guard preflight ? (image == nil && version == nil) : (image != nil && version?.isEmpty == false) else {
            throw ValidationError("Supply --preflight or both --image and --version")
        }
        let work = files.temporaryDirectory.appendingPathComponent("signed-check-" + UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: work) }
        let check = Check(work: work)
        let folder = work.appendingPathComponent("zip")
        try check.ditto(["-x", "-k", URL(fileURLWithPath: zip).path, folder.path])
        let app = folder.appendingPathComponent("Shaker.app")
        if let image {
            try check.judge(app: app, image: URL(fileURLWithPath: image))
        }
        let editor = Editor(binary: try Artifact.executable(in: app, version: version), work: work)
        let trusted = try Juicebox.accessible(trusted: Controls.trusted, required: requireAX)
        try editor.run(template: String(contentsOfFile: fixture, encoding: .utf8), releaseVersion: version, trusted: trusted)
        if trusted {
            let binary = try Artifact.executable(in: app, version: version)
            try EditorChecks.verifyRecovery(work: work) { try PackagedEditor.checkRecovery(binary, $0) }
            say("Packaged Shaker passed the Postcard autosave recovery check.")
        } else {
            print("::warning::Accessibility unavailable. Postcard autosave recovery was not exercised.")
        }
        #elseif os(Linux)
        guard ended, !preflight, !requireAX, zip == nil, image == nil, version == nil, fixture == nil else {
            throw ValidationError("Run the app check in juicebox. Linux accepts only --ended.")
        }
        try Juicebox.ended()
        say("juicebox ended")
        #else
        throw ValidationError("Only in the Linux job or its juicebox")
        #endif
    }
}

struct Check {
    let work: URL

    private func run(_ executable: String, _ arguments: [String]) throws -> Result {
        try Child(URL(fileURLWithPath: executable), arguments, in: work).wait()
    }

    func ditto(_ arguments: [String]) throws {
        try run("/usr/bin/ditto", arguments).requireSuccess("ditto")
    }

    func judge(app: URL, image: URL) throws {
        let changedApp = work.appendingPathComponent("changed.app")
        try ditto([app.path, changedApp.path])
        try Artifact.changeApp(changedApp)
        try Artifact.app.assess(original: app.path, changed: changedApp.path, run: run)
        say("App signed, stapled and notarized. codesign and spctl refused the changed copy.")
        try FileManager.default.removeItem(at: changedApp)

        // No mount or quarantine claims. Assess both images on the Mac filesystem.
        let original = work.appendingPathComponent("release.dmg")
        let changed = work.appendingPathComponent("changed.dmg")
        try FileManager.default.copyItem(at: image, to: original)
        try FileManager.default.copyItem(at: original, to: changed)
        try Artifact.changeImage(changed)
        try Artifact.image.assess(original: original.path, changed: changed.path, run: run)
        say("Disk image signed, stapled and notarized. codesign and spctl refused the changed copy.")
    }
}
