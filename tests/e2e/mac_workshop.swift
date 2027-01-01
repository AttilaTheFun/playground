import Foundation
#if os(macOS)
import AppKit
import ApplicationServices
#endif

private struct WorkshopFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private struct Workshop {
    let original: [String: Data]
    let target: String
    var newPath: String { "Sources/\(target)/High Tide.swift" }

    /// Accept a staged ContentOnly.shaker workshop or a Creative Album.
    /// Take every file into account, including the original BMP and WAV.
    init(_ folder: URL) throws {
        let entries = try Self.contents(folder)
        guard let editor = entries["Editor.swift"], let package = entries["Package.swift"],
              String(decoding: editor, as: UTF8.self).contains("navigator: .content"),
              String(decoding: editor, as: UTF8.self).contains(".image"),
              String(decoding: package, as: UTF8.self).contains("ShakerMedia") else {
            throw WorkshopFailure("Expected a content project with an image target")
        }
        let target: String
        if entries["Sources/CreativeWorkshop/Breakwater.swift"] != nil {
            target = "CreativeWorkshop"
        } else if entries["Sources/CreativeAlbum/Daybreak.swift"] != nil {
            target = "CreativeAlbum"
        } else {
            throw WorkshopFailure("Expected the workshop or Creative Album fixture")
        }
        let folders = ["Resources/" + target + "/", "Sources/" + target + "/Resources/"]
        guard folders.contains(where: { prefix in
            [".bmp", ".wav"].allSatisfy { suffix in
                entries.contains { $0.key.hasPrefix(prefix) && $0.key.hasSuffix(suffix) && !$0.value.isEmpty }
            }
        }) else {
            throw WorkshopFailure("Expected both original BMP and WAV files in the module’s resource directory")
        }
        self.original = entries
        self.target = target
        guard entries[newPath] == nil else { throw WorkshopFailure("Choose a fresh fixture without High Tide") }
    }

    static func contents(_ directory: URL) throws -> [String: Data] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        var result: [String: Data] = [:]
        var budget = 16 * 1024 * 1024
        func visit(_ url: URL, _ path: String) throws {
            let info = try url.resourceValues(forKeys: keys)
            guard info.isSymbolicLink == false, path.utf8.count < 1024, result.count < 256
            else { throw WorkshopFailure("Expected a small regular fixture without links") }
            if info.isDirectory == true {
                for entry in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) {
                    try visit(entry, (path.isEmpty ? "" : path + "/") + entry.lastPathComponent)
                }
            } else {
                guard info.isRegularFile == true, let size = info.fileSize, size <= budget
                else { throw WorkshopFailure("Unexpected file in the test package") }
                let data = try Data(contentsOf: url)
                guard size == data.count, result.updateValue(data, forKey: path) == nil
                else { throw WorkshopFailure("The test package changed during inspection") }
                budget -= size
            }
        }
        try visit(directory, "")
        return result
    }

    func stage(at directory: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        for (path, bytes) in original {
            let output = directory.appendingPathComponent(path)
            try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: output, options: .withoutOverwriting)
        }
    }

    static func gradient(swapped: Bool) -> Data {
        let first = swapped ? 0xFFC260 : 0x1E285B
        let last = swapped ? 0x1E285B : 0xFFC260
        return Data("""
        import ShakerEditor
        import ShakerMedia

        #Editor("Image") {
            ImageRecipe(
                source: .gradient(width: 320, height: 200, first: \(first), last: \(last)),
                effects: [],
                frozen: nil
            )
        }

        """.utf8)
    }

    func verify(_ directory: URL, adding image: Data? = nil) throws {
        var expected = original
        expected[newPath] = image
        let actual = try Self.contents(directory)
        guard actual == expected else {
            let changed = Set(actual.keys).union(expected.keys).filter { actual[$0] != expected[$0] }
            throw WorkshopFailure("Unexpected changes in \(changed.count) package files")
        }
    }
}

@main private enum MacWorkshop {
    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            if arguments.count == 2, arguments[0] == "--check-fixture" {
                let input = URL(fileURLWithPath: arguments[1], isDirectory: true)
                let workshop = try Workshop(input)
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try workshop.stage(at: copy)
                defer { try? FileManager.default.removeItem(at: copy) }
                try workshop.verify(copy)
                print("Verified fixture copy only. No app was launched.")
                return
            }
            guard arguments.count == 4, ["--open", "--ax"].contains(arguments[0]) else {
                throw WorkshopFailure("Usage: mac-workshop --open|--ax Shaker.app ContentOnly.shaker NEW_RESULTS")
            }
            #if os(macOS)
            let urls = arguments.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            let check = try InstalledWorkshop(app: urls[0], fixture: urls[1], proof: urls[2])
            try await check.run(interactive: arguments[0] == "--ax")
            #else
            throw WorkshopFailure("The installed application check requires macOS")
            #endif
        } catch {
            FileHandle.standardError.write(Data("Workshop check failed. \(error)\n".utf8))
            exit(1)
        }
    }
}

#if os(macOS)
@MainActor private final class InstalledWorkshop {
    let app: URL
    let proof: URL
    let workshop: Workshop
    let files = FileManager.default
    private let stamp = UUID()
    private var log = ""

    init(app: URL, fixture: URL, proof: URL) throws {
        guard app.pathExtension == "app", Bundle(url: app)?.bundleIdentifier == "com.LoganShire.Shaker"
        else { throw WorkshopFailure("Expected Shaker.app") }
        self.app = app
        self.proof = proof
        self.workshop = try Workshop(fixture)
        guard !files.fileExists(atPath: proof.path) else { throw WorkshopFailure("Choose a new results directory") }
        try files.createDirectory(at: proof, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    private func note(_ message: String) throws {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
        log += message + "\n"
        try Data(log.utf8).write(to: proof.appendingPathComponent("steps.log"), options: .atomic)
    }

    func run(interactive: Bool) async throws {
        if interactive && !AXIsProcessTrusted() {
            try note("Accessibility unavailable. No app launched and no visual edits checked.")
            throw WorkshopFailure("The --ax runner needs existing Accessibility access")
        }
        let home = files.temporaryDirectory.appendingPathComponent("workshop-" + stamp.uuidString, isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var safeToRemove = true
        defer { if safeToRemove { try? files.removeItem(at: home) } }
        let document = home.appendingPathComponent("Launch-" + stamp.uuidString + ".shaker", isDirectory: true)
        try workshop.stage(at: document)
        try ProjectStartup(home: home.path, phase: .first, stamp: stamp, prepare: true).run()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.allowsRunningApplicationSubstitution = false
        config.promptsUserIfNeeded = false
        config.addsToRecentItems = false
        config.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "TMPDIR": home.path + "/",
                              "ISO_SHAKER_PROJECTS_PROBE": stamp.uuidString]
        config.arguments = ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)"]
        let existing = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.LoganShire.Shaker")
            .map(\.processIdentifier))
        let process = try await NSWorkspace.shared.open([document], withApplicationAt: app, configuration: config)
        guard process.bundleURL?.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path,
              process.processIdentifier > 1, !existing.contains(process.processIdentifier) else {
            throw WorkshopFailure("Failed to launch a new instance of the expected application")
        }
        safeToRemove = false
        do {
            try check(process, home: home, document: document, interactive: interactive)
        } catch {
            safeToRemove = await stop(process)
            throw error
        }
        safeToRemove = await stop(process)
        guard safeToRemove else { throw WorkshopFailure("The test app did not terminate") }
        try workshop.verify(document, adding: interactive ? Workshop.gradient(swapped: false) : nil)
        try note(interactive ? "PASS New Media, Swap ends and Undo on disk" : "PASS installed package opening")
    }

    private func stop(_ process: NSRunningApplication) async -> Bool {
        if !process.isTerminated { _ = process.terminate() }
        for _ in 0..<100 where !process.isTerminated { try? await Task.sleep(for: .milliseconds(100)) }
        return process.isTerminated
    }

    private func check(_ process: NSRunningApplication, home: URL, document: URL, interactive: Bool) throws {
        try ProjectStartup(home: home.path, phase: .first, stamp: stamp, prepare: false, expectsDocument: true)
            .run(timeout: 45)
        let receipt = home.appendingPathComponent("Library/Application Support/shaker/.startup-\(stamp.uuidString).json")
        try files.copyItem(at: receipt, to: proof.appendingPathComponent("startup.json"))
        try workshop.verify(document)
        try note("Opened \(workshop.target) through Launch Services. All \(workshop.original.count) files unchanged.")
        if interactive {
            try exercise(process, document: document)
        } else {
            try note("Launch only. No visual controls or edits were exercised.")
        }
    }

    /// Read only the launched application's windows. No synthesized input,
    /// pasteboard access, foreground switching or global UI queries.
    private func exercise(_ process: NSRunningApplication, document: URL) throws {
        let application = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 2)

        func value(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, key as CFString, &result) == .success else { return nil }
            return result
        }

        func wait<T>(_ detail: String, for read: () -> T?) throws -> T {
            let deadline = ProcessInfo.processInfo.systemUptime + 20
            while !process.isTerminated && ProcessInfo.processInfo.systemUptime < deadline {
                if let value = read() { return value }
                Thread.sleep(forTimeInterval: 0.1)
            }
            throw WorkshopFailure("Timed out waiting for " + detail)
        }

        func control(_ name: String, role: String = "AXButton") throws -> AXUIElement {
            func find(_ item: AXUIElement, depth: Int) -> AXUIElement? {
                guard depth < 40 else { return nil }
                let actualRole = value(item, "AXRole") as? String
                if actualRole == role, value(item, "AXEnabled") as? Bool != false,
                   ["AXIdentifier", "AXTitle", "AXDescription", "AXHelp"].contains(where: {
                       value(item, $0) as? String == name
                   }) { return item }
                if actualRole == "AXTextArea" || actualRole == "AXBrowser" { return nil }
                for child in value(item, "AXChildren") as? [AXUIElement] ?? [] {
                    if let match = find(child, depth: depth + 1) { return match }
                }
                return nil
            }
            return try wait(name) {
                for window in value(application, "AXWindows") as? [AXUIElement] ?? [] {
                    if let match = find(window, depth: 0) { return match }
                }
                return nil
            }
        }

        func press(_ name: String) throws {
            let button = try control(name)
            guard AXUIElementPerformAction(button, "AXPress" as CFString) == .success else {
                throw WorkshopFailure("Could not press " + name)
            }
        }

        func expect(_ step: String, swapped: Bool) throws {
            let file = document.appendingPathComponent(workshop.newPath)
            let expected = Workshop.gradient(swapped: swapped)
            let actual: Data = try wait(step + " to autosave") {
                guard let data = try? Data(contentsOf: file), data == expected else { return nil }
                return data
            }
            try workshop.verify(document, adding: actual)
            try actual.write(to: proof.appendingPathComponent(step + ".swift"), options: .withoutOverwriting)
            try note(step + " matched the full Swift recipe and all original files.")
        }

        try press("gallery-new-media")
        let field = try control("new-media-name", role: "AXTextField")
        let title = "High Tide"
        guard AXUIElementSetAttributeValue(field, "AXValue" as CFString, title as CFString) == .success,
              value(field, "AXValue") as? String == title else {
            throw WorkshopFailure("Could not set the document name")
        }
        try press("new-media-create")
        try expect("01-created", swapped: false)
        try press("Swap ends")
        try expect("02-swapped", swapped: true)
        try press("Undo")
        try expect("03-restored", swapped: false)
    }
}
#endif
