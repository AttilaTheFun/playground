// A standalone probe of the installed Mac editor. Only target the new child
// process and optionally its generated Postcard child. Never type into an
// existing window, use the clipboard or request system permissions.
import Foundation
#if os(macOS)
import ApplicationServices
import Darwin
import Vision
#endif

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private enum Postcard {
    static let manifest = """
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(
        name: "Postcard",
        platforms: [.macOS(.v14)],
        products: [.executable(name: "Postcard", targets: ["Postcard"]),
                   .library(name: "Swatches", targets: ["Swatches"])],
        targets: [.executableTarget(name: "Postcard"), .target(name: "Swatches")]
    )

    """
    // The two guest labels never occur verbatim in the editor. A source line
    // or a preview's own title cannot satisfy the rendering checks.
    static let app = """
    import SwiftUI

    @main
    struct PostcardApp: App {
        var body: some Scene {
            WindowGroup { Greeting(text: "Morning " + "app") }
        }
    }

    #Preview("Sunset") {
        Greeting(text: "Evening " + "canvas")
    }

    """
    static let greeting = """
    import SwiftUI

    struct Greeting: View {
        let text: String
        @State private var ready = false
        var body: some View {
            Text(ready ? text : "Waiting").font(.title).padding()
                .task {
                    try? await Task.sleep(for: .milliseconds(20))
                    ready = true
                }
        }
    }

    #Preview("Studio") {
        Greeting(text: "Companion")
    }

    // Edit here
    """
    static let samples = """
    import SwiftUI

    #Preview("Ink") { Text("First " + "sample") }
    \(String(repeating: "// More swatches\n", count: 160))
    #Preview("Ink") { Text("Second " + "sample").font(.title) }
    """
    static let files = ["Package.swift": manifest, "Sources/Postcard/PostcardApp.swift": app,
                        "Sources/Postcard/Greeting.swift": greeting, "Sources/Swatches/Samples.swift": samples]

    static func day(_ value: Int) -> String {
        greeting.replacingOccurrences(of: "Companion", with: "Day \(value)")
            .replacingOccurrences(of: "// Edit here", with: "")
    }

    static func create(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        for (path, content) in files {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: file, options: .withoutOverwriting)
        }
    }
}

#if SIGNED_CHECK
public enum PackagedEditor {
    public static func checkRecovery(_ binary: URL, _ evidence: URL) throws {
        let driver = try Driver(proof: evidence, screenshots: false)
        try driver.run(binary, issues: true)
    }
}
#else
@main private enum MacEditor {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 2, args[0] == "--fixture" {
                try Postcard.create(URL(fileURLWithPath: args[1]))
                print("Created Postcard fixture only. No UI was exercised.")
                return
            }
            let options = Set(args.dropFirst(4))
            guard args.count == options.count + 4, args[0] == "--app", args[2] == "--proof",
                  options.isSubset(of: ["--issues", "--screenshots", "--run-postcard"]),
                  !options.isSuperset(of: ["--issues", "--run-postcard"]) else {
                throw Failure("Usage: mac-editor --app Shaker.app --proof new-directory [--issues | --run-postcard] [--screenshots]")
            }
            #if os(macOS)
            let app = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
            guard let bundle = Bundle(url: app), bundle.bundleIdentifier == "com.LoganShire.Shaker",
                  let binary = bundle.executableURL else { throw Failure("Expected the ordinary Shaker.app bundle") }
            let driver = try Driver(proof: URL(fileURLWithPath: args[3]), screenshots: options.contains("--screenshots"),
                                    runPostcard: options.contains("--run-postcard"))
            try driver.run(binary, issues: options.contains("--issues"))
            #else
            throw Failure("Interactive editor checks require macOS")
            #endif
        } catch {
            FileHandle.standardError.write(Data("Mac editor test failed. \(error)\n".utf8))
            exit(1)
        }
    }
}
#endif

#if os(macOS)
private final class Driver {
    private typealias Element = AXUIElement
    private let child = Process()
    private lazy var app = AXUIElementCreateApplication(child.processIdentifier)
    private let files = FileManager.default
    private let home = URL(fileURLWithPath: "/tmp/shaker-editor-" + UUID().uuidString)
    private var package: URL { home.appendingPathComponent("Postcard") }
    private var greeting: URL { package.appendingPathComponent("Sources/Postcard/Greeting.swift") }
    private let proof: URL
    private let screenshots: Bool
    private let runPostcard: Bool
    private var log = ""

    init(proof: URL, screenshots: Bool, runPostcard: Bool = false) throws {
        self.runPostcard = runPostcard
        self.proof = proof
        self.screenshots = screenshots
        try files.createDirectory(at: proof, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    private func note(_ message: String) throws {
        print(message)
        log += message + "\n"
        try Data(log.utf8).write(to: proof.appendingPathComponent("steps.log"), options: .atomic)
    }

    func run(_ binary: URL, issues: Bool) throws {
        do {
            try note(issues ? "Checking autosave conflicts and recovery" : "Checking editor shortcuts, preview, Run and export")
            guard AXIsProcessTrusted() else { throw Failure("Missing macOS Accessibility permission (AX) for this runner") }
            guard CGPreflightPostEventAccess() else { throw Failure("Missing permission to post keyboard events") }
            guard !screenshots || CGPreflightScreenCaptureAccess() else {
                throw Failure("Missing Screen Recording permission for --screenshots")
            }
            try files.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: home) }
            let tmp = home.appendingPathComponent("tmp")
            try files.createDirectory(at: tmp, withIntermediateDirectories: false)
            try Postcard.create(package)
            if issues { try Data(Postcard.day(1).utf8).write(to: greeting, options: .atomic) }
            var env = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "TMPDIR": tmp.path + "/",
                       "ISO_DRIVER": "none", "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"]
            for key in ["USER", "LOGNAME", "__CF_USER_TEXT_ENCODING", "SECURITYSESSIONID"] {
                env[key] = ProcessInfo.processInfo.environment[key]
            }
            child.environment = env
            child.executableURL = binary
            child.currentDirectoryURL = home
            var arguments = ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)"]
            if !issues {
                // Reopen with the review mark left by an edit-only agent.
                // NSArgumentDomain affects only this child. MCP stays off.
                arguments += ["-dev.isomer.shaker.mcp.pendingReview.v1",
                              "(\"\(greeting.resolvingSymlinksInPath().path)\")"]
            }
            child.arguments = arguments
            child.standardInput = FileHandle.nullDevice
            try child.run()
            defer {
                if child.isRunning { child.terminate() }
                for _ in 0..<40 where child.isRunning { usleep(50_000) }
                if child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
                child.waitUntilExit()
            }
            AXUIElementSetMessagingTimeout(app, 2)
            try exercise(issues: issues)
            try note(issues ? "PASS Mac editor autosave recovery" : "PASS Mac editor")
        } catch {
            try? note("FAILED. \((error as? Failure)?.description ?? "System operation failed")")
            throw error
        }
    }

    private func value(_ element: Element, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func link(_ element: Element, _ key: String) -> Element? {
        guard let node = value(element, key), CFGetTypeID(node) == AXUIElementGetTypeID() else { return nil }
        return (node as! Element)
    }

    private var windows: [Element] { value(app, "AXWindows") as? [Element] ?? [] }

    private func named(_ item: Element, _ name: String) -> Bool {
        ["AXTitle", "AXDescription", "AXValue"].contains {
            guard let text = value(item, $0) as? String else { return false }
            return text == name || (name.hasSuffix("…") && text == name.dropLast() + "...")
        }
    }

    private func find(_ roots: [Element], depth: Int = 0, _ match: (Element, String) -> Bool) -> Element? {
        guard depth < 36 else { return nil }
        for item in roots {
            let role = value(item, "AXRole") as? String ?? ""
            if match(item, role) { return item }
            // Native source text areas own the declaration gutter buttons.
            guard role != "AXBrowser" else { continue }
            let children = value(item, "AXChildren") as? [Element] ?? []
            if let found = find(children, depth: depth + 1, match) { return found }
        }
        return nil
    }

    @discardableResult
    private func wait<T>(_ label: String, seconds: Double = 10, _ check: () throws -> T?) throws -> T {
        let until = Date().addingTimeInterval(seconds)
        repeat {
            guard child.isRunning else { throw Failure("Shaker exited while waiting for " + label) }
            if let match = try check() { return match }
            usleep(100_000)
        } while Date() < until
        let focus = link(app, "AXFocusedUIElement").flatMap { value($0, "AXRole") as? String } ?? "none"
        throw Failure("Timed out waiting for \(label). Shaker has \(windows.count) windows. Focus role \(focus).")
    }

    @discardableResult
    private func menu(_ title: String) throws -> Element {
        try wait("menu item " + title) { () -> Element? in
            guard let bar = link(app, "AXMenuBar") else { return nil }
            return find([bar]) { item, role in
                role == "AXMenuItem" && named(item, title)
                    && value(item, "AXEnabled") as? Bool != false
            }
        }
    }

    private func id(_ name: String, in window: Element? = nil) -> Element? {
        find(window.map { [$0] } ?? windows) { item, _ in value(item, "AXIdentifier") as? String == name }
    }

    @discardableResult
    private func button(_ title: String) throws -> Element {
        try wait("button " + title) {
            find(windows) { item, role in
                role == "AXButton" && named(item, title) && value(item, "AXEnabled") as? Bool != false
            }
        }
    }

    private func press(_ item: Element, modal: Bool = false) throws {
        if modal { AXUIElementSetMessagingTimeout(item, 1) }
        let result = AXUIElementPerformAction(item, "AXPress" as CFString)
        // runModal() can hold the original AX RPC open until the next action.
        // The corresponding panel is always checked separately.
        guard result == .success || (modal && result == .cannotComplete) else {
            throw Failure("AXPress failed (\(result.rawValue))")
        }
    }

    private func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) throws {
        for down in [true, false] {
            guard child.isRunning, let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                throw Failure("Keyboard event unavailable")
            }
            event.flags = flags
            event.postToPid(child.processIdentifier)
        }
    }

    private func set(_ field: Element, to text: String) -> Bool {
        AXUIElementSetAttributeValue(field, "AXValue" as CFString, text as CFString) == .success
            && value(field, "AXValue") as? String == text
    }

    private func until(_ label: String, seconds: Double = 10, _ ready: () throws -> Bool) throws {
        try wait(label, seconds: seconds) { try ready() ? true : nil }
    }

    // Open and Save panels forward their keyboard input to a view service.
    // Posting only to the app misses that service. Only ever send a panel
    // keystroke when our disposable child owns the front window.
    private func panelKey(_ code: CGKeyCode, _ flags: CGEventFlags = []) throws {
        for down in [true, false] {
            guard child.isRunning, value(app, "AXFrontmost") as? Bool == true,
                  link(app, "AXFocusedWindow") != nil, windows.count >= 2,
                  let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                throw Failure("The test app must own the front panel")
            }
            event.flags = flags
            event.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }

    private func go(to folder: URL, saving: Bool = false) throws {
        let path = folder.resolvingSymlinksInPath().path + "/"
        guard path.hasPrefix(home.resolvingSymlinksInPath().path + "/"),
              files.fileExists(atPath: folder.path) else { throw Failure("Expected a private fixture directory") }
        try button("Cancel")
        usleep(600_000)
        try panelKey(5, [.maskCommand, .maskShift]) // Go to Folder
        usleep(300_000)
        try until("Go to Folder field") {
            guard let field = link(app, "AXFocusedUIElement"),
                  let role = value(field, "AXRole") as? String,
                  ["AXTextField", "AXComboBox"].contains(role) else { return false }
            return set(field, to: path)
        }
        usleep(350_000)
        try panelKey(36)
        usleep(500_000)
        if saving {
            // Don't send a save action until the panel itself shows the new
            // private folder. Never accept a replace confirmation.
            try wait("private destination in the save panel") {
                find(windows) { item, role in
                    ["AXPopUpButton", "AXMenuButton"].contains(role) && named(item, folder.lastPathComponent)
                }
            }
        }
    }

    private func destination() throws -> URL {
        let url = home.appendingPathComponent("Test-" + UUID().uuidString.prefix(8))
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func editor(_ text: String) throws -> Element {
        let type = text == Postcard.app ? "PostcardApp.swift" :
            text.contains("struct Greeting: View") ? "Greeting.swift" : "new SwiftUI entry"
        return try wait("exact \(type) text in the editor (\(text.utf8.count) bytes)") {
            find(windows) { item, role in role == "AXTextArea" && value(item, "AXValue") as? String == text }
        }
    }

    private func quickOpen(_ name: String, source: String, snapshot stage: String? = nil,
                           directory: String = "Sources/Postcard") throws {
        try menu("Open Quickly…")
        try key(31, [.maskCommand, .maskShift])
        try note("Requested Open Quickly for " + name)
        let query = try wait("Open Quickly field") { id("quick-open-query") }
        guard set(query, to: name) else { throw Failure("Could not enter Open Quickly query") }
        try wait("matching quick-open result for " + name) {
            find(windows) { item, role in
                guard role != "AXTextArea", role != "AXTextField" else { return false }
                return ["AXTitle", "AXDescription", "AXValue"].contains {
                    (value(item, $0) as? String)?.contains(directory + "/" + name) == true
                }
            }
        }
        try button("Open")
        if let stage { try snapshot(stage) }
        try key(36)
        try until("Open Quickly to close") { id("quick-open-query") == nil }
        _ = try editor(source)
        try note("⇧⌘O selected " + name)
    }

    private func select(_ range: CFRange, in source: String) throws {
        let text = try editor(source)
        var target = range
        _ = AXUIElementSetAttributeValue(text, "AXFocused" as CFString, kCFBooleanTrue)
        guard let selection = AXValueCreate(.cfRange, &target),
              AXUIElementSetAttributeValue(text, "AXSelectedTextRange" as CFString, selection) == .success else {
            throw Failure("Could not select the expected range in Greeting.swift")
        }
        try until("keyboard focus in the source editor") {
            guard let focus = link(app, "AXFocusedUIElement") else { return false }
            return CFEqual(focus, text)
        }
    }

    private func editAndUndo() throws {
        let source = Postcard.greeting
        try select(CFRange(location: source.utf16.count, length: 0), in: source)
        try key(11) // physical B key at the end of a comment, using a US input source
        func verify(_ step: String, _ expected: String) throws {
            _ = try editor(expected)
            try until(step + " to autosave") { (try? Data(contentsOf: greeting)) == Data(expected.utf8) }
            try note(step + " autosaved the exact expected bytes of Greeting.swift")
        }
        try verify("Keyboard edit", source + "b")
        try snapshot("02-edit")
        try key(6, .maskCommand)
        try verify("Undo", source)
        try snapshot("02-undo")
        try key(6, [.maskCommand, .maskShift])
        try verify("Redo", source + "b")
        try snapshot("02-redo")
        try key(6, .maskCommand)
        try verify("Undo again", source)
    }

    private func typeDay(_ keyCode: CGKeyCode, replacing day: Int, with next: Int) throws {
        try note("Typing Day \(next) in the test preview declaration")
        let source = Postcard.day(day)
        let digit = (source as NSString).range(of: String(day))
        guard digit.length == 1 else { throw Failure("Missing day in test source") }
        try select(CFRange(location: digit.location, length: 1), in: source)
        try key(keyCode)
        _ = try editor(Postcard.day(next))
    }

    private func checkDisk(_ day: Int, at url: URL? = nil) throws {
        guard (try? Data(contentsOf: url ?? greeting)) == Data(Postcard.day(day).utf8) else {
            throw Failure("Expected exact Day \(day) bytes in " + (url?.lastPathComponent ?? "Greeting.swift"))
        }
    }

    private func checkSettled(_ day: Int) throws {
        try until("Day \(day) saved on disk with no autosave warning", seconds: 15) {
            (try? Data(contentsOf: greeting)) == Data(Postcard.day(day).utf8) && id("autosave-problem") == nil
        }
        _ = try editor(Postcard.day(day))
        try checkDisk(day)
    }

    private func conflict(day: Int, keyCode: CGKeyCode) throws {
        try checkDisk(day)
        try note("Editing Day \(day) in Shaker while a second writer holds its file lock")
        // Hold the same advisory lock checked by ProjectFile.save. No attempt
        // can commit our draft before we observe it, even on a slow VM. The
        // atomic replacement changes the inode and releases no unrelated lock.
        do {
            let writer = try FileHandle(forReadingFrom: greeting)
            defer { try? writer.close() }
            guard flock(writer.fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
                throw Failure("Could not reserve the private Greeting.swift for a second writer")
            }
            try typeDay(keyCode, replacing: day, with: day + 1)
            try checkDisk(day)
            try Data(Postcard.day(day + 2).utf8).write(to: greeting, options: .atomic)
        }
        try note("External writer saved Day \(day + 2). Waiting for the conflict controls.")
        try wait("conflicting edit warning") { id("autosave-problem") }
        try button("Review Disk Copy…")
        try button("Show Backup")
        try button("Save a Copy…")
        _ = try editor(Postcard.day(day + 1))
        try checkDisk(day + 2)
        try note("Conflict preserved Day \(day + 1) in the editor and Day \(day + 2) on disk")
    }

    private func copyDraft() throws -> URL {
        let directory = try destination()
        let copy = directory.appendingPathComponent("Greeting Copy.swift")
        try note("Saving the unsaved Day 2 draft separately")
        try press(button("Save a Copy…"), modal: true)
        try go(to: directory, saving: true)
        try press(button("Save"))
        try until("the separate copy of Day 2") { (try? Data(contentsOf: copy)) == Data(Postcard.day(2).utf8) }
        _ = try editor(Postcard.day(2))
        try checkDisk(3)
        try files.copyItem(at: copy, to: proof.appendingPathComponent("Greeting Copy.swift"))
        try note("Save a Copy preserved the draft separately while retaining the external Day 3 file")
        return copy
    }

    private func review(_ choice: String, stage: String) throws {
        let previous = Set(ownWindows().map(\.number))
        try press(button("Review Disk Copy…"), modal: true)
        try button("Reload from Disk")
        try button("Save My Edits")
        try snapshot(stage, window: ownWindows().first { !previous.contains($0.number) }?.number)
        try note("Both recovery choices available. Selecting " + choice)
        let action = try button(choice)
        let response = AXUIElementPerformAction(action, "AXPress" as CFString)
        // SwiftUI may invalidate the alert's AX element mid-press. In
        // either case verify dismissal, exact disk bytes and editor text.
        guard response == .success || response == .attributeUnsupported else {
            throw Failure("Recovery choice press failed (\(response.rawValue))")
        }
        try until("conflict dialog to close") {
            find(windows, { item, role in role == "AXButton" && named(item, choice) }) == nil
        }
    }

    private func recoveryFile(day: Int) throws -> URL {
        let folder = home.appendingPathComponent("Library/Application Support/Shaker Backups/Before Autosave")
            .resolvingSymlinksInPath()
        guard folder.path.hasPrefix(home.resolvingSymlinksInPath().path + "/") else {
            throw Failure("Recovery folder is outside the test home")
        }
        let expected = Data(Postcard.day(day).utf8)
        for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.pathExtension == "swift" {
            let local = folder.appendingPathComponent(url.lastPathComponent)
            guard try files.attributesOfItem(atPath: local.path)[.type] as? FileAttributeType == .typeRegular,
                  local.path == local.resolvingSymlinksInPath().path else { continue }
            if (try? Data(contentsOf: local)) == expected { return local }
            try note("A recovery file was found but did not match the expected content.")
        }
        throw Failure("No recovery copy with the exact reviewed Day \(day) bytes")
    }

    private func readOnlyFailure() throws {
        try checkDisk(4)
        guard let mode = try files.attributesOfItem(atPath: greeting.path)[.posixPermissions] as? NSNumber else {
            throw Failure("Could not determine Greeting.swift permissions")
        }
        func restore() throws { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: greeting.path) }
        try note("Protecting Greeting.swift to exercise failed saves")
        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: greeting.path)
        do {
            try typeDay(22, replacing: 4, with: 6)
            try wait("failed save warning") { id("autosave-problem") }
            try button("Show Backup")
            try button("Save a Copy…")
            try button("Retry Save")
            try checkDisk(4)
            try snapshot("07-save-failed")
            _ = try editor(Postcard.day(6))
            try checkDisk(4)
        } catch {
            try? restore()
            throw error
        }
        try restore()
        try note("Write permission restored. Waiting without issuing any command")
        try checkSettled(6)
        try snapshot("08-auto-retry")
        try note("Shaker retried automatically and saved the exact Day 6 draft")
    }

    private func recoverEdits() throws {
        // Give the recovery actions the full editor width on small displays.
        if id("start-swiftui-preview") != nil {
            try key(36, [.maskCommand, .maskAlternate])
            try until("preview pane to hide") { id("start-swiftui-preview") == nil }
        }
        try conflict(day: 1, keyCode: 19) // 2
        try snapshot("01-conflict")
        let saved = try copyDraft()
        try snapshot("02-kept-copy")
        try review("Reload from Disk", stage: "03-review-disk")
        try checkSettled(3)
        try checkDisk(2, at: saved)
        try snapshot("04-reloaded")
        try note("Reload from Disk selected Day 3. The Day 2 draft is safe in its separate copy.")

        try conflict(day: 3, keyCode: 21) // 4
        try review("Save My Edits", stage: "05-review-edits")
        try checkSettled(4)
        let recovery = try recoveryFile(day: 5)
        try files.copyItem(at: recovery, to: proof.appendingPathComponent("Before Autosave.swift"))
        try snapshot("06-kept-edits")
        try note("Save My Edits committed Day 4 and preserved the reviewed Day 5 file in Before Autosave")

        try readOnlyFailure()
        try checkDisk(2, at: saved)
        try checkDisk(5, at: recovery)
        try files.copyItem(at: greeting, to: proof.appendingPathComponent("Greeting.swift"))
    }

    private func reveal() throws {
        try menu("Reveal in Project Navigator")
        let path = "source-Sources/Postcard/Greeting.swift"
        func row() -> Element? {
            find(windows) { item, role in
                value(item, "AXIdentifier") as? String == path ||
                    ((role == "AXRow" || role == "AXStaticText") && named(item, "Greeting.swift"))
            }
        }
        // Give Reveal a visible job to do even if Quick Open expanded the row.
        if row() != nil {
            try key(1, [.maskCommand, .maskControl]) // Hide Sidebar
            try until("navigator hidden before Reveal") { row() == nil }
            usleep(300_000)
            try snapshot("02-hidden")
        }
        try key(38, [.maskCommand, .maskShift])
        try wait("revealed Greeting.swift in the navigator") { row() }
        _ = try editor(Postcard.greeting)
        try note("⇧⌘J revealed Greeting.swift without changing the active source")
    }

    private func guest(_ expected: String, window: Element, stage: String) throws {
        // The Wasm renderer may expose a native AXStaticText or draw into a
        // surface. In the latter case require the actual pixels via Vision.
        var source = "AX"
        try until("guest text “\(expected)” (use --screenshots for a graphical renderer)", seconds: 30) {
            if find([window], { node, role in
                role == "AXStaticText" && named(node, expected)
            }) != nil { return true }
            guard screenshots else { return false }
            let probe = home.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? files.removeItem(at: probe) }
            try capture(probe)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(url: probe, options: [:]).perform([request])
            source = "Vision"
            return (request.results ?? []).contains {
                guard let line = $0.topCandidates(1).first else { return false }
                return line.confidence >= 0.6 && line.string == expected
            }
        }
        try snapshot(stage)
        try note("\(source) confirmed “\(expected)” in \(stage)")
    }

    private func ownWindows() -> [(number: Int, layer: Int)] {
        guard child.isRunning, screenshots, CGPreflightScreenCaptureAccess() else { return [] }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                               kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard item[kCGWindowOwnerPID as String] as? Int == Int(child.processIdentifier),
                  let number = item[kCGWindowNumber as String] as? Int, number > 0,
                  let layer = item[kCGWindowLayer as String] as? Int,
                  let bounds = item[kCGWindowBounds as String] as? [String: Double],
                  (bounds["Width"] ?? 0) > 100, (bounds["Height"] ?? 0) > 80 else { return nil }
            return (number, layer)
        }
    }

    private func capture(_ file: URL, window: Int? = nil) throws {
        guard let target = ownWindows().first(where: { item in
            if let window { return item.number == window }
            return item.layer == 0
        }) else {
            throw Failure("Missing Shaker window for screenshot")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(target.number)", file.path]
        try process.run()
        for _ in 0..<100 where process.isRunning { usleep(50_000) }
        if process.isRunning {
            process.terminate()
            throw Failure("Window capture timed out")
        }
        guard process.terminationStatus == 0, files.fileExists(atPath: file.path) else {
            throw Failure("Could not capture the test window")
        }
    }

    private func snapshot(_ stage: String, window: Int? = nil) throws {
        guard screenshots else { return }
        usleep(300_000)
        try capture(proof.appendingPathComponent(stage + ".png"), window: window)
        try note("Captured \(stage).png")
    }

    private func inspectFileMenu() throws {
        guard screenshots else { return }
        guard let bar = link(app, "AXMenuBar"),
              let file = find([bar], { item, role in role == "AXMenuBarItem" && named(item, "File") }) else {
            try note("File menu heading unavailable for capture")
            return
        }
        let previous = Set(ownWindows().map(\.number))
        do { try press(file, modal: true) }
        catch {
            try note("File menu did not accept AXPress for a separate menu image")
            return
        }
        usleep(250_000)
        // A menu can belong to a system process. Never capture that process
        // or substitute a full-desktop screenshot.
        if let menu = ownWindows().first(where: { !previous.contains($0.number) }) {
            try snapshot("01-file-menu", window: menu.number)
        } else {
            try note("No separate File menu window owned by Shaker. Skipped menu capture.")
        }
        try key(53) // dismiss the menu before sending any other shortcut
        usleep(250_000)
    }

    private func gutter(_ source: String, in window: Element) throws -> Element {
        let lines = source.components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: { $0.hasPrefix("#Preview") }) else {
            throw Failure("Expected a preview in the fixture")
        }
        return try wait("accessible gutter at line \(index + 1)") {
            id("launch-preview-\(index + 1)", in: window)
        }
    }

    // The native runner launches the product as a direct child. Restrict
    // guest AX reads to that child. All control actions still go to Shaker.
    private func postcardPID() throws -> Int32? {
        guard child.isRunning else { throw Failure("Shaker exited before Postcard") }
        let task = Process()
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-P", String(child.processIdentifier), "-x", "Postcard"]
        task.standardOutput = output
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus == 1 { return nil }
        let raw = output.fileHandleForReading.readDataToEndOfFile()
        guard task.terminationStatus == 0,
              let pid = Int32(String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1, child.isRunning else { throw Failure("Expected a single Postcard child") }
        return pid
    }

    private func reviewPostcard(in window: Element) throws {
        let button = try wait("one-time native build review") { id("native-product-approve", in: window) }
        let fixture = package.resolvingSymlinksInPath()
        guard fixture.deletingLastPathComponent().path == home.resolvingSymlinksInPath().path,
              fixture.lastPathComponent == "Postcard", named(button, "Trust, Build and Run Once"),
              find([window], { item, _ in named(item, fixture.path) || named(item, package.path) }) != nil,
              id("native-product-stop", in: window) == nil,
              try postcardPID() == nil else {
            throw Failure("Run must ask before building the private Postcard fixture")
        }
        try snapshot("04-review")
        guard runPostcard else {
            try note("Run requested one-time approval. No native build requested.")
            return
        }
        // Never approve an imported project or a modified fixture.
        let paths = try files.subpathsOfDirectory(atPath: fixture.path)
        var remaining = Postcard.files
        for path in paths {
            let file = fixture.appendingPathComponent(path)
            let type = try files.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
            if type == .typeDirectory { continue }
            guard type == .typeRegular, let expected = remaining.removeValue(forKey: path),
                  try Data(contentsOf: file) == Data(expected.utf8) else {
                throw Failure("Unexpected file in Postcard before approval")
            }
        }
        guard remaining.isEmpty else { throw Failure("Incomplete Postcard before approval") }
        try press(button)
        try wait("native Stop button") { id("native-product-stop", in: window) }
        try wait("native Postcard to run", seconds: 180) { () -> Element? in
            guard let status = id("native-product-status", in: window) else { return nil }
            if named(status, "Running") { return status }
            guard id("native-product-stop", in: window) != nil else { throw Failure("Postcard build stopped") }
            return nil
        }
        let pid = try wait("Postcard child") { try postcardPID() }
        let running = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(running, 2)
        try wait("native Postcard greeting", seconds: 30) {
            guard try postcardPID() == pid else { throw Failure("Native Postcard exited") }
            let guestWindows = value(running, "AXWindows") as? [Element] ?? []
            return find(guestWindows) { item, role in role == "AXStaticText" && named(item, "Morning app") }
        }
        try note("AX confirmed Morning app in the approved Postcard child.")
        _ = AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
        try until("Postcard review window to regain focus") {
            guard let focus = link(app, "AXFocusedWindow") else { return false }
            return CFEqual(window, focus)
        }
        try snapshot("04-run")
    }

    private func previewAndRun() throws {
        try quickOpen("PostcardApp.swift", source: Postcard.app)
        let editorWindow = try wait("main editor window") { link(app, "AXFocusedWindow") }
        try wait("preview toggle") { id("toggle-preview", in: editorWindow) }
        if let bar = link(app, "AXMenuBar"),
           let show = find([bar], { item, role in role == "AXMenuItem" && named(item, "Show Preview") }) {
            try press(show)
        }
        try wait("preview control") { id("start-swiftui-preview", in: editorWindow) }
        try wait("named Sunset preview") {
            find([editorWindow]) { item, role in role == "AXStaticText" && named(item, "Sunset") }
        }
        func expectReview() throws {
            try wait("pending companion review") {
                find([editorWindow]) { item, _ in named(item, "Press Resume to preview this edit.") }
            }
        }
        try expectReview()
        // Force a preparation failure in the companion, then reopen the
        // canvas to check the review mark survived that failed Resume.
        try Data((Postcard.greeting + "\n#Preview").utf8).write(to: greeting, options: .atomic)
        try press(button("Resume"))
        try wait("invalid companion diagnostic") {
            find([editorWindow]) { item, _ in
                ["AXTitle", "AXDescription", "AXValue"].contains {
                    (value(item, $0) as? String)?.contains("Expected arguments or a body after #Preview") == true
                }
            }
        }
        try Data(Postcard.greeting.utf8).write(to: greeting, options: .atomic)
        try key(36, [.maskCommand, .maskAlternate])
        try until("preview pane to hide") { id("start-swiftui-preview") == nil }
        try snapshot("03-preview-hidden")
        try press(gutter(Postcard.app, in: editorWindow))
        try wait("preview pane to return") { id("start-swiftui-preview") }
        try expectReview()
        guard id("stop-swiftui-preview", in: editorWindow) == nil else {
            throw Failure("A gutter press bypassed pending companion review")
        }
        try press(button("Resume"))
        try until("preview build", seconds: 90) {
            guard let start = id("start-swiftui-preview", in: editorWindow) else { return false }
            return named(start, "Refresh") || id("stop-swiftui-preview", in: editorWindow) != nil
        }
        try guest("Evening canvas", window: editorWindow, stage: "03-preview")
        try button("Refresh")
        try note("Greeting.swift held automatic preview through a failed Resume. A successful Resume restored Refresh.")
        try menu("Run")
        try key(15, .maskCommand)
        let product = try wait("separate Postcard application window", seconds: 90) {
            windows.first { window in
                !CFEqual(window, editorWindow) && value(window, "AXTitle") as? String == "Postcard"
                    && id("show-inspector", in: window) != nil
            }
        }
        try wait("editor Stop control") { id("stop-product", in: editorWindow) }
        guard let focus = link(app, "AXFocusedWindow"), CFEqual(product, focus) else {
            throw Failure("Run did not focus its own window")
        }
        try reviewPostcard(in: product)
        try key(13, .maskCommand)
        try until("Run window to close and editor Run to return") {
            !windows.contains { CFEqual($0, product) } && windows.contains { CFEqual($0, editorWindow) }
                && id("run-product", in: editorWindow) != nil
        }
        try until("no remaining Postcard child") { try postcardPID() == nil }
        try guest("Evening canvas", window: editorWindow, stage: "05-return")
        try note("⌘R opened the Postcard Run window. ⌘W closed it and preserved the preview.")

        try key(36, [.maskCommand, .maskAlternate])
        try until("preview pane to hide") { id("start-swiftui-preview") == nil }
        try quickOpen("Samples.swift", source: Postcard.samples, directory: "Sources/Swatches")
        try select(CFRange(location: 0, length: 0), in: Postcard.samples)
        try key(125, .maskCommand) // Move to the bottom, scrolling the second declaration into view.
        try until("second Ink preview to scroll into view") {
            let text = try editor(Postcard.samples)
            guard let raw = value(text, "AXVisibleCharacterRange"), CFGetTypeID(raw) == AXValueGetTypeID() else {
                return false
            }
            var visible = CFRange()
            return AXValueGetValue(raw as! AXValue, .cfRange, &visible)
                && visible.location > 0 && visible.location + visible.length >= Postcard.samples.utf16.count
        }
        try press(gutter(Postcard.samples, in: editorWindow))
        try wait("repeated name selector") { id("preview-selector", in: editorWindow) }
        try wait("library preview", seconds: 90) { id("stop-swiftui-preview", in: editorWindow) }
        try guest("Second sample", window: editorWindow, stage: "05-library")
        try wait("Run still selects Postcard") {
            find([editorWindow]) { item, role in
                (role == "AXPopUpButton" || role == "AXMenuButton") && named(item, "Postcard")
            }
        }
        try note("The scrolled gutter launched the second Ink preview in Swatches without changing Run.")
    }

    private func export() throws {
        let directory = try destination()
        try press(menu("Export…"))
        try wait("Swift package export option") {
            find(windows) { item, _ in named(item, "Swift package (.zip)") }
        }
        try snapshot("06-export")
        try press(button("Export…"), modal: true)
        try go(to: directory, saving: true)
        try press(button("Export"))
        let url = directory.appendingPathComponent("Postcard.zip")
        try until("Swift package ZIP on disk") { files.fileExists(atPath: url.path) }
        // ProjectExport writes a stored ZIP. Compare each exact, known body
        // and relative path without extracting any archive to the filesystem.
        let archive = try Data(contentsOf: url)
        guard archive.starts(with: [0x50, 0x4b, 3, 4]), Postcard.files.allSatisfy({ path, source in
            archive.range(of: Data((path + source).utf8)) != nil
        }) else { throw Failure("Export omitted or changed a package source") }
        try archive.write(to: proof.appendingPathComponent("Postcard.zip"), options: .withoutOverwriting)
        try note("File › Export wrote a Swift package ZIP with the manifest and all three original Swift files")
    }

    private func newProject() throws {
        let directory = try destination()
        try menu("New Project…")
        try note("Creating a new SwiftUI package with ⌘N")
        try key(45, .maskCommand)
        try go(to: directory, saving: true)
        try press(button("Next"), modal: true)
        try wait("SwiftUI App template") {
            find(windows) { item, role in role == "AXPopUpButton" && named(item, "SwiftUI App") }
        }
        // The template alert is above the normal window level.
        try snapshot("07-template", window: ownWindows().first?.number)
        try press(button("Create"))
        let project = directory.appendingPathComponent("My App.shaker", isDirectory: true)
        let manifest = project.appendingPathComponent("Package.swift")
        let configuration = project.appendingPathComponent("Editor.swift")
        let source = project.appendingPathComponent("Sources/MyApp/App.swift")
        try until("new package, editor configuration and SwiftUI entry") {
            [manifest, configuration, source].allSatisfy { files.fileExists(atPath: $0.path) }
        }
        let package = try String(contentsOf: manifest, encoding: .utf8)
        let settings = try String(contentsOf: configuration, encoding: .utf8)
        let entry = try String(contentsOf: source, encoding: .utf8)
        guard package.contains(#"name: "My App""#), package.contains(#".executableTarget(name: "MyApp")"#),
              settings.contains("import ShakerEditorDescription"), settings.contains("navigator: .files"),
              settings.contains(".source"), entry.contains("@main"), entry.contains("#Preview") else {
            throw Failure("Unexpected SwiftUI template or editor configuration")
        }
        _ = try editor(entry)
        try snapshot("07-new")
        try note("⌘N created My App.shaker with Editor.swift and selected Sources/MyApp/App.swift")
        try exportAfterAddingHelpers(to: project, source: source, entry: entry)
    }

    // An external editor adds two files after Shaker has already indexed the
    // starter. Only File > Export should refresh the list in this exercise.
    private func exportAfterAddingHelpers(to project: URL, source: URL, entry: String) throws {
        let view = """
        import SwiftUI
        struct Tagline: View { var body: some View { Text(words) } }
        #Preview("Studio") { Text("Only in the preview") }
        """
        let words = #"let words = "Printed by the new helper""#
        let views = "Sources/MyApp/Views", model = "Sources/MyApp/Model"
        for (path, text) in [(views + "/Tagline.swift", view), (model + "/Words.swift", words)] {
            let file = project.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        }
        let updated = entry.replacingOccurrences(of: #"Text("Hello, world!")"#, with: "Tagline()")
        guard updated != entry else { throw Failure("Could not connect the new helpers") }
        try Data(updated.utf8).write(to: source, options: .atomic)
        _ = try editor(updated)
        try press(menu("Export…"))
        try wait("package export after adding helpers") {
            find(windows) { item, _ in named(item, "Swift package (.zip)") }
        }
        try press(button("Cancel"))
        try until("export sheet to close") {
            find(windows, { item, _ in named(item, "Swift package (.zip)") }) == nil
        }
        _ = try editor(updated)
        try quickOpen("Tagline.swift", source: view, directory: views)
        try quickOpen("Words.swift", source: words, directory: model)
        try note("File › Export refreshed both new helpers and kept the selected SwiftUI entry")
    }

    private func exercise(issues: Bool) throws {
        try until("Shaker to initialize a disposable home", seconds: 30) {
            files.fileExists(atPath: home.appendingPathComponent("Library/Application Support/shaker/Projects/Examples/Package.swift").path)
                && !windows.isEmpty
        }
        _ = AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        try menu("Open…")
        let initial = try wait("Shaker editor") { windows.first }
        let title = value(initial, "AXTitle") as? String ?? ""
        try note("Launched Shaker. AX window title is " + (title == "Shaker" ? "Shaker" : title.isEmpty ? "hidden" : "custom"))
        if !issues { try snapshot("01-title") }
        try note("Opening the private Postcard folder with ⌘O")
        try key(31, .maskCommand)
        try go(to: package)
        try press(button("Open"))
        _ = try editor(Postcard.app)
        if issues {
            try quickOpen("Greeting.swift", source: Postcard.day(1))
            try recoverEdits()
            return
        }
        try wait("package product picker") { id("package-product") }
        try wait("Postcard selected") {
            find(windows) { item, role in
                (role == "AXPopUpButton" || role == "AXMenuButton") && named(item, "Postcard")
            }
        }
        try wait("editor Run control") { id("run-product") }
        try note("⌘O opened a Swift package and exposed product and Run controls")
        try snapshot("01-sidebar")
        try inspectFileMenu()
        try quickOpen("Greeting.swift", source: Postcard.greeting, snapshot: "02-quick-open")
        try reveal()
        try snapshot("02-navigator")
        try editAndUndo()
        try previewAndRun()
        try export()
        try newProject()
    }
}
#endif
