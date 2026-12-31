// Run against an ordinary Shaker build, in a disposable macOS test account.
// Edits autosave only to the app's copies in a disposable test home.
// Do not drive another app, request system permission or read a credential.
import Foundation
#if os(macOS)
import ApplicationServices
import Darwin
#if !SIGNED_CHECK
import Vision
#endif
#else
import Glibc
#endif

private struct Fixture {
    let binary: URL
    let catalog: OrbitFixture?
    let original: String
    let burst: String
    let broken = "public func gravityV1("
    let home = URL(fileURLWithPath: "/tmp/shaker-orbit-" + UUID().uuidString)
    let evidence: URL
    let mode: String
    var support: URL { home.appendingPathComponent("Library/Application Support") }
    var orbit: URL { support.appendingPathComponent("shaker/BundledOrbit/Orbit") }
    var examples: URL { support.appendingPathComponent("shaker/BundledProjects/Examples") }
    var installed: URL {
        orbit.appendingPathComponent("Orbit/Abilities/Gravity.swift")
    }

    init(_ arguments: [String]) throws {
        guard (6...7).contains(arguments.count), arguments[0] == "--app", ["--examples", "--catalog"].contains(arguments[2]),
              arguments[4] == "--proof", arguments.count == 6 || ["--headless", "--ax", "--visual", "--consent", "--quit", "--samples"].contains(arguments[6]) else {
            throw Failure("Usage: live-product-mac --app Shaker.app (--catalog OrbitProject.json | --examples package-root) --proof new-directory [--headless|--ax|--visual|--consent|--quit|--samples]")
        }
        mode = arguments.count == 7 ? arguments[6] : "--ax"
        let app = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
        if app.pathExtension == "app" {
            guard let bundle = Bundle(url: app), bundle.bundleIdentifier == "com.LoganShire.Shaker",
                  let executable = bundle.executableURL else { throw Failure("Expected Shaker.app") }
            binary = executable
        } else {
            binary = app
        }
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { throw Failure("Missing Shaker executable") }
        let reference = URL(fileURLWithPath: arguments[3]).resolvingSymlinksInPath()
        if arguments[2] == "--catalog" {
            let package = try OrbitFixture(catalog: reference)
            catalog = package
            original = package.original
        } else {
            catalog = nil
            let source = reference.appendingPathComponent(OrbitFixture.gravity)
            let attributes = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard source.resolvingSymlinksInPath().path == source.path, attributes.isRegularFile == true,
                  let size = attributes.fileSize, size <= 65_536 else { throw Failure("Expected a small local Gravity.swift") }
            original = try String(contentsOf: source, encoding: .utf8)
        }
        burst = original.replacingOccurrences(of: #"\breturn\s+0(?:\.0+)?\b"#, with: "return airborne * 4.0",
                                                options: .regularExpression)
        guard burst != original, original.contains("func gravityV1(") else { throw Failure("Expected stock Gravity.swift") }
        evidence = URL(fileURLWithPath: arguments[5])
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }
}

private final class Report {
    let folder: URL
    private var log = ""

    init(_ folder: URL) { self.folder = folder }

    func note(_ text: String) throws {
        print(text)
        log += text + "\n"
        try Data(log.utf8).write(to: folder.appendingPathComponent("steps.log"), options: .atomic)
    }
}

/// No discovery requests, token access or preference changes. Ask the
/// normal helper to initialize and check that it offers setup instructions.
private func requireDisabled(_ fixture: Fixture) throws {
    let input = Pipe(), output = Pipe(), errors = Pipe()
    try input.fileHandleForWriting.write(contentsOf: Data(
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#.utf8) + [10])
    try input.fileHandleForWriting.close()
    let helper = try launch(fixture.binary, ["--mcp"], home: fixture.home, input: input, output: output, errors: errors)
    defer { stop(helper) }
    for _ in 0..<100 where helper.isRunning { usleep(50_000) }
    guard !helper.isRunning, helper.terminationStatus == 0,
          output.fileHandleForReading.readDataToEndOfFile().isEmpty,
          String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("Open Shaker")
    else { throw Failure("Expected disabled --mcp") }
}

private func checkWorker(_ fixture: Fixture, report: Report) throws {
    let input = Pipe(), output = Pipe()
    let worker = try launch(fixture.binary, ["live-function-worker"], home: fixture.home, input: input, output: output)
    defer { try? input.fileHandleForWriting.close(); stop(worker) }
    func send(_ request: Object) throws -> Object {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: request) + [10])
        guard let result = try JSONSerialization.jsonObject(with: line(output.fileHandleForReading)) as? Object else {
            throw Failure("Invalid live worker reply")
        }
        return result
    }
    for (source, expected) in [(fixture.original, 0), (fixture.burst, 4), (fixture.broken, 4), (fixture.original, 0)] {
        let result = try send(["compile": ["name": "gravityV1", "source": source]])
        if source == fixture.broken {
            guard result["failure"] != nil else { throw Failure("Broken Swift compiled") }
        } else if result["ready"] == nil { throw Failure("Stock or edited Swift failed to compile") }
        for (sample, value) in [([5, 9, 1, 0], 0), ([8, 4, 1, 1], expected)] {
            let result = try send(["call": ["_0": sample]])["value"] as? Object
            guard result?["_0"] as? Float == Float(value) else { throw Failure("Wrong worker result") }
        }
    }
    try report.note("Worker passed. Ground 0, air 0 → 4 → 4 after broken Swift → 0.")
}

#if !SIGNED_CHECK
@main private struct MacLiveProductCommand {
    static func main() {
        do {
            if try !MacLiveProduct.run(Array(CommandLine.arguments.dropFirst())) { exit(2) }
        } catch {
            FileHandle.standardError.write(Data("Live product: \(error)\n".utf8))
            exit(1)
        }
    }
}
#endif

/// The release checker links this driver so its isolated boot needs no
/// checkout, additional executable or Accessibility grant for a helper.
public enum MacLiveProduct {
    public static func run(_ arguments: [String]) throws -> Bool {
        signal(SIGPIPE, SIG_IGN)
        let fixture = try Fixture(arguments)
        let report = Report(fixture.evidence)
        do {
            return try run(fixture, report)
        } catch {
            try? report.note("FAILED. \((error as? Failure)?.description ?? "Unexpected system error")")
            throw error
        }
    }

    private static func run(_ fixture: Fixture, _ report: Report) throws -> Bool {
        let files = FileManager.default
        try files.createDirectory(at: fixture.home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: fixture.home) }
        try files.createDirectory(at: fixture.home.appendingPathComponent("tmp"), withIntermediateDirectories: false)
        try requireDisabled(fixture)
        try report.note("Fresh home refused --mcp.")
        if !["--quit", "--samples"].contains(fixture.mode) { try checkWorker(fixture, report: report) }
        if fixture.mode == "--headless" {
            try report.note("Headless check complete. UI and live editing untested.")
            return true
        }
        #if os(macOS)
        // NSArgumentDomain exercises the legacy grant without touching any
        // preference outside this process. Require the migration notice below.
        let prior = fixture.mode == "--consent" ? ["-dev.isomer.shaker.mcp.access.v1", "preview"] : []
        // A different desktop test may have left its last selection in
        // the login session's preferences. Isolate just the first launch.
        let app = try launch(fixture.binary, prior + ["-dev.isomer.shaker.selectedItem", "/orbit",
                                                    "-ApplePersistenceIgnoreState", "YES"], home: fixture.home)
        defer { stop(app) }
        for _ in 0..<200 where app.isRunning && !files.fileExists(atPath: fixture.installed.path) { usleep(100_000) }
        guard app.isRunning, (try? Data(contentsOf: fixture.installed)) == Data(fixture.original.utf8) else {
            throw Failure("Shaker did not install stock Gravity.swift in the private home")
        }
        if let catalog = fixture.catalog {
            try catalog.verify(in: fixture.orbit)
            try report.note("All \(catalog.files.count) installed Orbit files match the generated catalog.")
        } else {
            try report.note("Fresh launch installed Gravity.swift unchanged.")
        }
        let controls = Controls(app, fixture: fixture, report: report)
        guard controls.available else {
            try report.note("PARTIAL. No approved UI controls for \(fixture.mode). The requested UI checks did not run.")
            return false
        }
        if fixture.mode != "--visual" { try controls.activate() }
        if fixture.mode != "--visual" && fixture.mode != "--samples" {
            try controls.setPreview(visible: true)
        }
        if fixture.mode == "--samples" {
            try controls.checkSamples()
            return true
        } else if fixture.mode == "--quit" {
            try checkQuit(controls, fixture: fixture, report: report)
            return true
        } else if fixture.mode == "--consent" {
            try checkConsent(controls, fixture: fixture, report: report)
            return true
        } else {
            try exercise(controls, fixture: fixture, report: report)
        }
        try requireDisabled(fixture)
        try expectDisk(fixture.installed, fixture.original, in: fixture)
        try report.note("PASS. Access revoked, --mcp refused and Undo autosaved the original Gravity.swift.")
        return true
        #else
        throw Failure("Use --headless outside macOS")
        #endif
    }
}

#if os(macOS)
private enum Button: String {
    case setup = "MCP Setup"
    case editOnly = "Allow Editing"
    case live = "Start Live Preview"
    case apply = "Apply"
    case grant = "Allow Editing & Preview"
    case disable = "Disconnect and Turn Off"
    case begin = "Begin flight"
    case resume = "Continue"
    case flights = "Flights"
    case pause = "Pause"
    case resumeFlight = "Resume"
    case done = "Done"
    case jump = "Jump"
    case cancel = "Cancel"
    case open = "Open"
    case save = "Save"
    case retry = "Retry Save"
    case discard = "Discard Changes"
    case ok = "OK"
    case start = "Start"
    case retryRun = "Try again"
    case push = "Push vase"
    case reset = "Reset"

    var identifier: String? {
        switch self {
        case .setup: "open-mcp-setup"
        case .editOnly: "mcp-enable"
        case .live: "start-live-preview"
        case .grant: "mcp-enable-preview"
        case .disable: "mcp-disable"
        default: nil
        }
    }

    // The flight button includes an arrow. Setup ends in an ellipsis.
    func matches(_ label: String) -> Bool {
        label.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            .caseInsensitiveCompare(rawValue) == .orderedSame
    }
}

private final class Controls {
    private let process: Process
    private lazy var app: AXUIElement = {
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 2)
        return app
    }()
    private var primaryWindow: Int?
    private let visual: Bool
    private let fixture: Fixture
    private let report: Report
    typealias Press = () throws -> Void

    init(_ process: Process, fixture: Fixture, report: Report) {
        self.process = process
        self.fixture = fixture
        self.report = report
        visual = fixture.mode == "--visual"
    }

    var available: Bool {
        if visual { return CGPreflightPostEventAccess() && CGPreflightScreenCaptureAccess() }
        return AXIsProcessTrusted() && (fixture.mode != "--samples" || CGPreflightPostEventAccess())
    }

    private func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func find(_ button: Button, in element: AXUIElement, enclosing: AXUIElement? = nil,
                      depth: Int = 0) -> AXUIElement? {
        guard depth < 36 else { return nil }
        let role = value(element, "AXRole") as? String
        if role == "AXTextArea" || role == "AXOutline" { return nil }
        let target = role == "AXButton" ? element : enclosing
        if let target, value(target, "AXEnabled") as? Bool != false {
            if let id = button.identifier, value(element, "AXIdentifier") as? String == id { return target }
            for key in ["AXTitle", "AXDescription", "AXValue"] {
                if let text = value(element, key) as? String, button.matches(text) { return target }
            }
        }
        for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
            if let found = find(button, in: child, enclosing: target, depth: depth + 1) { return found }
        }
        return nil
    }

    private func axPress(_ element: AXUIElement, name: String) throws {
        let status = AXUIElementPerformAction(element, "AXPress" as CFString)
        guard status == .success else { throw Failure("AXPress \(name) failed, code \(status.rawValue)") }
    }

    // Locate a SwiftUI list row by its own file name, never by position or
    // the contents of a source editor.
    func locate(_ name: String, row: Bool = false, in scope: AXUIElement? = nil) throws -> AXUIElement {
        func match(_ element: AXUIElement, _ parent: AXUIElement?, _ depth: Int) -> AXUIElement? {
            guard depth < 36 else { return nil }
            let role = value(element, "AXRole") as? String
            guard role != "AXTextArea" else { return nil }
            let item = role == "AXRow" ? element : parent
            if row, let item, let id = value(element, "AXIdentifier") as? String,
               id == "source-Orbit/Abilities/" + name || (name == "Examples" && id == "open-examples") {
                return item
            }
            for key in ["AXValue", "AXTitle", "AXDescription"] {
                guard let title = value(element, key) as? String else { continue }
                if row, let item, title == name || title.hasPrefix(name + ",") { return item }
                if !row, title == name || title.split(whereSeparator: \.isWhitespace).joined(separator: " ") == name {
                    return element
                }
            }
            for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
                if let found = match(child, item, depth + 1) { return found }
            }
            return nil
        }
        let until = Date().addingTimeInterval(8)
        repeat {
            let roots = scope.map { [$0] } ?? (value(app, "AXWindows") as? [AXUIElement] ?? [])
            for window in roots {
                if let found = match(window, nil, 0) { return found }
            }
            usleep(100_000)
        } while process.isRunning && Date() < until
        throw Failure("No \(name) in the package editor")
    }

    func select(_ name: String, before: () throws -> Void = {}) throws {
        let row = try locate(name, row: true)
        try before()
        if AXUIElementSetAttributeValue(row, "AXSelected" as CFString, kCFBooleanTrue) != .success {
            try axPress(row, name: name)
        }
    }

    private func menuItem(_ name: String, in picker: AXUIElement? = nil) throws -> AXUIElement {
        func search(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth < 7 else { return nil }
            if value(element, "AXRole") as? String == "AXMenuItem",
               let title = value(element, "AXTitle") as? String,
               title == name || (["Undo", "Redo"].contains(name) && title.hasPrefix(name + " "))
                   || (name == "Quit Shaker" && value(element, "AXMenuItemCmdChar") as? String == "Q"
                       && value(element, "AXMenuItemCmdModifiers") as? Int == 0),
               value(element, "AXEnabled") as? Bool != false { return element }
            for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
                if let match = search(child, depth: depth + 1) { return match }
            }
            return nil
        }
        let until = Date().addingTimeInterval(5)
        repeat {
            if let picker {
                if let item = search(picker, depth: 0) { return item }
            } else if let bar = value(app, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
               let item = search(bar as! AXUIElement, depth: 0) { return item }
            usleep(100_000)
        } while process.isRunning && Date() < until
        throw Failure("No enabled \(name) in \(picker == nil ? "the Shaker menu" : "the product picker")")
    }

    private func key(_ code: CGKeyCode, flags: CGEventFlags = []) throws {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                throw Failure("Could not create a keyboard event")
            }
            event.flags = flags
            try post(event)
        }
    }

    func setup() throws {
        if visual {
            try key(43, flags: .maskCommand) // Command-comma
            usleep(400_000)
            if let pane = try visualButton(.setup) { try pane() }
        } else {
            try axPress(menuItem("MCP Setup…"), name: "MCP Setup")
        }
    }

    func disconnect() throws {
        try setup()
        try button(.disable)()
        _ = try button(.editOnly)
        try closeSettings(disabled: true)
        try listener(fixture, running: false)
        try requireDisabled(fixture)
    }

    func undo(redo: Bool = false) throws {
        if visual {
            try key(6, flags: redo ? [.maskShift, .maskCommand] : .maskCommand)
        } else {
            let name = redo ? "Redo" : "Undo"
            try axPress(menuItem(name), name: name)
        }
    }

    func openPackage(_ folder: URL) throws {
        guard folder == fixture.orbit || folder == fixture.examples,
              folder.resolvingSymlinksInPath().path.hasPrefix(fixture.home.resolvingSymlinksInPath().path + "/"),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path) else {
            throw Failure("Expected an installed package in the disposable home")
        }
        // Use the application's File > Examples commands. A signed
        // check can use AX without sending keystrokes to a panel service.
        let name = folder == fixture.examples ? "Show Examples" : "Show Orbit"
        try axPress(menuItem(name), name: name)
    }

    // Find only the unmodified contents of our known, private test file.
    // Never use a screen coordinate or the system clipboard to edit a file.
    func editor(_ source: String, in scope: AXUIElement? = nil) throws -> AXUIElement {
        func findText(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth < 36 else { return nil }
            let role = value(element, "AXRole") as? String
            if role == "AXTextArea" {
                return value(element, "AXValue") as? String == source ? element : nil
            }
            guard role != "AXOutline", role != "AXTable" else { return nil }
            for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
                if let match = findText(child, depth: depth + 1) { return match }
            }
            return nil
        }
        let until = Date().addingTimeInterval(10)
        repeat {
            for window in scope.map({ [$0] }) ?? windows {
                if let text = findText(window, depth: 0) { return text }
            }
            usleep(60_000)
        } while process.isRunning && Date() < until
        throw Failure("No source editor with the expected test text")
    }

    func append(_ suffix: String, to source: String) throws {
        try insert(suffix, range: CFRange(location: source.utf16.count, length: 0),
                   into: editor(source), expecting: source + suffix)
    }

    func replace(_ source: String, with replacement: String, in window: AXUIElement) throws {
        try insert(replacement, range: CFRange(location: 0, length: source.utf16.count),
                   into: editor(source, in: window), expecting: replacement)
    }

    private func insert(_ replacement: String, range: CFRange, into text: AXUIElement, expecting result: String) throws {
        var selectionRange = range
        _ = AXUIElementSetAttributeValue(text, "AXFocused" as CFString, kCFBooleanTrue)
        guard let selection = AXValueCreate(.cfRange, &selectionRange),
              AXUIElementSetAttributeValue(text, "AXSelectedTextRange" as CFString, selection) == .success else {
            throw Failure("Could not set the selection in Shaker’s source editor")
        }
        let status = AXUIElementSetAttributeValue(text, "AXSelectedText" as CFString, replacement as CFString)
        guard status == .success, value(text, "AXValue") as? String == result else {
            throw Failure("Could not edit Shaker’s source (AX \(status.rawValue))")
        }
    }

    enum Request { case quit, close }
    enum Answer { case cancel, failedSave }

    // Capture the destination before typing a final edit. The request must
    // arrive while the new bytes are still waiting for the debounce.
    func request(_ request: Request, failure: Answer? = nil, before: () throws -> Void = {}) throws {
        let command: AXUIElement
        var closing: AXUIElement?
        switch request {
        case .quit:
            command = try menuItem("Quit Shaker")
        case .close:
            guard let windows = value(app, "AXWindows") as? [AXUIElement], windows.count == 1,
                  let window = windows.first, let close = value(window, "AXCloseButton"),
                  CFGetTypeID(close) == AXUIElementGetTypeID() else {
                throw Failure("Expected a single editor window with a Close button")
            }
            closing = window
            command = close as! AXUIElement
        }
        AXUIElementSetMessagingTimeout(command, 1)
        try before()
        let status = AXUIElementPerformAction(command, "AXPress" as CFString)
        guard [.success, .cannotComplete, .invalidUIElement].contains(status) else {
            throw Failure("Could not request \(request) (AX \(status.rawValue))")
        }
        let until = Date().addingTimeInterval(10)
        while process.isRunning && Date() < until {
            if let alert = savePrompt() {
                guard let failure else { throw Failure("Unexpected save prompt on ordinary \(request)") }
                let choice: Button = failure == .cancel ? .cancel : .save
                guard let target = find(choice, in: alert) else { throw Failure("No \(choice.rawValue) on save failure") }
                let result = AXUIElementPerformAction(target, "AXPress" as CFString)
                guard [.success, .cannotComplete, .invalidUIElement].contains(result) else {
                    throw Failure("Could not choose \(choice.rawValue) (AX \(result.rawValue))")
                }
                if failure == .failedSave {
                    _ = try locate("Shaker kept the editor open.")
                    try button(.ok)()
                }
                for _ in 0..<60 {
                    if process.isRunning, savePrompt() == nil { return }
                    usleep(50_000)
                }
                throw Failure("Shaker did not return to the editor after \(request)")
            }
            if failure == nil, let closing, let windows = value(app, "AXWindows") as? [AXUIElement],
               !windows.contains(where: { CFEqual($0, closing) }) { return }
            usleep(50_000)
        }
        guard failure == nil, !process.isRunning, process.terminationReason == .exit,
              process.terminationStatus == 0 else { throw Failure("Unexpected outcome after \(request)") }
    }

    private func savePrompt() -> AXUIElement? {
        for window in value(app, "AXWindows") as? [AXUIElement] ?? [] {
            for alert in (value(window, "AXSheets") as? [AXUIElement] ?? []) + [window] {
                if find(.discard, in: alert) != nil, find(.cancel, in: alert) != nil,
                   find(.save, in: alert) != nil { return alert }
            }
        }
        return nil
    }

    func button(_ name: Button, seconds: Double = 12, in scope: AXUIElement? = nil) throws -> Press {
        let until = Date().addingTimeInterval(seconds)
        repeat {
            guard process.isRunning else { throw Failure("Shaker exited while locating \(name.rawValue)") }
            if visual {
                if let press = try visualButton(name) { return press }
            } else {
                let roots = scope.map { [$0] } ?? (value(app, "AXWindows") as? [AXUIElement] ?? [])
                for window in roots {
                    if let element = find(name, in: window) {
                        return { try self.axPress(element, name: name.rawValue) }
                    }
                }
            }
            usleep(120_000)
        } while Date() < until
        throw Failure("No enabled \(name.rawValue) button in Shaker via \(fixture.mode)")
    }

    func closeSettings(disabled: Bool = false) throws {
        let marker: Button = disabled ? .editOnly : .disable
        _ = try button(marker)
        if visual {
            // Send Command-W only to our child while its own Setup window is frontmost.
            try key(13, flags: .maskCommand)
        } else {
            for window in value(app, "AXWindows") as? [AXUIElement] ?? [] {
                if find(marker, in: window) != nil, let close = value(window, "AXCloseButton"),
                   CFGetTypeID(close) == AXUIElementGetTypeID() {
                    return try axPress(close as! AXUIElement, name: "Close Settings")
                }
            }
            throw Failure("Setup did not expose its Close button")
        }
    }

    private struct Window: Equatable {
        let number: Int
        let frame: CGRect
    }

    private func window() -> Window? {
        guard process.isRunning else { return nil }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [Object] ?? []
        guard let item = windows.first(where: {
            $0[kCGWindowOwnerPID as String] as? Int == Int(process.processIdentifier)
                && $0[kCGWindowLayer as String] as? Int == 0
        }), let id = item[kCGWindowNumber as String] as? Int, id > 0,
           let bounds = item[kCGWindowBounds as String] as? [String: Double],
           let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
           w > 100, h > 100 else { return nil }
        return Window(number: id, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    private func capture(_ target: Window, to file: URL) throws {
        guard CGPreflightScreenCaptureAccess(), window() == target else { throw Failure("Window unavailable") }
        let command = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let shot = try launch(command, ["-x", "-o", "-l\(target.number)", file.path], home: fixture.home)
        defer { stop(shot) }
        for _ in 0..<100 where shot.isRunning { usleep(50_000) }
        guard !shot.isRunning, shot.terminationStatus == 0,
              FileManager.default.fileExists(atPath: file.path) else { throw Failure("No screenshot") }
    }

    func picture(_ name: String) throws {
        guard CGPreflightScreenCaptureAccess() else { return }
        guard let target = window() else { return }
        // Never retain a screenshot of the connection settings.
        if name == "01-title" { primaryWindow = target.number }
        guard target.number == primaryWindow else { return }
        do {
            try capture(target, to: report.folder.appendingPathComponent(name + ".png"))
            try report.note("Captured \(name).png.")
        } catch {
            try report.note("Could not capture \(name).png.")
        }
    }

    // Post only to the app in this disposable home, never globally.
    private func post(_ event: CGEvent) throws {
        guard process.isRunning, CGPreflightPostEventAccess() else { throw Failure("Event posting unavailable") }
        event.postToPid(process.processIdentifier)
    }

    private func visualButton(_ button: Button) throws -> Press? {
        #if SIGNED_CHECK
        throw Failure("Visual automation is unavailable in signed-check")
        #else
        guard let target = window() else { return nil }
        let file = fixture.home.appendingPathComponent("window.png")
        defer { try? FileManager.default.removeItem(at: file) }
        try capture(target, to: file)
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        text.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(url: file, options: [:]).perform([text])
        let matches = (text.results ?? []).filter {
            guard let line = $0.topCandidates(1).first, line.confidence >= 0.7 else { return false }
            return button.matches(line.string)
        }
        guard matches.count == 1, let box = matches.first?.boundingBox else { return nil }
        let point = CGPoint(x: target.frame.minX + box.midX * target.frame.width,
                            y: target.frame.minY + (1 - box.midY) * target.frame.height)
        return {
            guard self.window() == target else { throw Failure("Test window moved before click") }
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                          mouseButton: .left) else { throw Failure("Cannot create test click") }
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                try self.post(event)
                usleep(40_000)
            }
        }
        #endif
    }
}

// Run the shipped products through the normal package editor. Ignore the
// editor's inline preview even while a new window is being constructed.
private extension Controls {
    var windows: [AXUIElement] { value(app, "AXWindows") as? [AXUIElement] ?? [] }

    func waitFor(_ description: String, seconds: Double = 10,
                 _ find: () -> AXUIElement?) throws -> AXUIElement {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if let result = find() { return result }
            usleep(60_000)
        } while process.isRunning && Date() < deadline
        throw Failure("Did not find \(description)")
    }

    func first(in root: AXUIElement, matching: (AXUIElement) -> Bool) -> AXUIElement? {
        func visit(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            guard depth < 36, let role = value(element, "AXRole") as? String,
                  !["AXTextArea", "AXOutline", "AXTable"].contains(role) else { return nil }
            if matching(element) { return element }
            for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
                if let result = visit(child, depth + 1) { return result }
            }
            return nil
        }
        return visit(root, 0)
    }

    // Preview visibility is an editor preference, shared across launches.
    // Set it through the same toolbar action a user would press.
    func activate() throws {
        _ = try waitFor("the Shaker editor window", seconds: 20) { windows.first }
        _ = AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
    }

    func setPreview(visible: Bool) throws {
        let target = visible ? "Hide Preview" : "Show Preview"
        let toggle = try waitFor("preview toolbar button") {
            for window in windows {
                if let control = first(in: window, matching: {
                    value($0, "AXRole") as? String == "AXButton"
                        && value($0, "AXIdentifier") as? String == "toggle-preview"
                }) { return control }
            }
            return nil
        }
        if !["AXDescription", "AXTitle", "AXHelp"].contains(where: { value(toggle, $0) as? String == target }) {
            try axPress(toggle, name: "Toggle Preview")
        }
        _ = try menuItem(target)
    }

    func launchProduct(_ name: String, title: String, editor: AXUIElement) throws -> AXUIElement {
        func picker() -> AXUIElement? {
            first(in: editor) { item in
                guard let role = value(item, "AXRole") as? String,
                      ["AXPopUpButton", "AXMenuButton", "AXComboBox", "AXButton"].contains(role) else { return false }
                return value(item, "AXIdentifier") as? String == "package-product"
                    || ["Slalom", "ReadingRoom"].contains(value(item, "AXValue") as? String ?? "")
            }
        }
        func selected(_ item: AXUIElement) -> Bool {
            ["AXValue", "AXTitle", "AXDescription"].contains { value(item, $0) as? String == name }
        }
        let choice = try waitFor("package product picker", picker)
        if !selected(choice) {
            AXUIElementSetMessagingTimeout(choice, 1)
            let result = AXUIElementPerformAction(choice, "AXPress" as CFString)
            guard [.success, .cannotComplete].contains(result) else { throw Failure("Cannot open product picker") }
            try axPress(menuItem(name, in: choice), name: name)
            _ = try waitFor("selected \(name) product") {
                guard let current = picker(), selected(current) else { return nil }
                return current
            }
        }
        return try runSelectedProduct(title: title, editor: editor)
    }

    func runSelectedProduct(title: String, editor: AXUIElement, replacing prior: AXUIElement? = nil) throws -> AXUIElement {
        try axPress(menuItem("Run"), name: "Run \(title)")
        let product = try waitFor("separate \(title) window", seconds: 25) {
            let all = windows
            guard all.contains(where: { CFEqual($0, editor) }) else { return nil }
            if let prior, all.contains(where: { CFEqual($0, prior) }) { return nil }
            return all.first {
                !CFEqual($0, editor) && value($0, "AXTitle") as? String == title
                    && value($0, "AXMinimized") as? Bool != true
            }
        }
        try report.note("Project > Run opened a separate \(title) window alongside the editor.")
        return product
    }

    func finishProduct(_ product: AXUIElement, editor: AXUIElement, close: Bool) throws {
        if close {
            guard let control = value(product, "AXCloseButton"), CFGetTypeID(control) == AXUIElementGetTypeID()
            else { throw Failure("No product window close button") }
            try axPress(control as! AXUIElement, name: "Close product")
        } else {
            try axPress(menuItem("Stop"), name: "Stop")
        }
        try waitForClose(product, editor: editor)
    }

    func waitForClose(_ product: AXUIElement, editor: AXUIElement) throws {
        _ = try waitFor("editor after closing product") {
            let all = windows
            guard !all.contains(where: { CFEqual($0, product) }) else { return nil }
            return all.first(where: { CFEqual($0, editor) })
        }
    }

    func focus(_ window: AXUIElement) throws {
        _ = AXUIElementPerformAction(window, "AXRaise" as CFString)
        _ = AXUIElementSetAttributeValue(window, "AXMain" as CFString, kCFBooleanTrue)
        _ = try waitFor("focus in the original Shaker window") {
            guard let focused = value(app, "AXFocusedWindow"), CFEqual(focused, window) else { return nil }
            return window
        }
    }

    // No clicks, AXRaise or focus assignment in the new window. Keyboard
    // commands and gamepad polling share the viewport's first-responder gate.
    func checkRunFocus() throws {
        let source = try editor(fixture.original)
        guard let owner = value(source, "AXWindow"), CFGetTypeID(owner) == AXUIElementGetTypeID()
        else { throw Failure("Cannot identify the Gravity.swift editor window") }
        let host = owner as! AXUIElement
        let orbit = try runSelectedProduct(title: "Orbit", editor: host)
        let play = try waitFor("Orbit title in the focused Run window") {
            guard let focused = value(app, "AXFocusedWindow"), CFEqual(focused, orbit) else { return nil }
            return find(.begin, in: orbit) ?? find(.resume, in: orbit)
        }
        if CGPreflightPostEventAccess() {
            try key(36) // Return
            _ = try button(.jump, in: orbit)
            try key(35) // P
            _ = try button(.resumeFlight, in: orbit)
            try report.note("Return began Orbit and P paused it without a click in the Run window.")
        } else {
            try axPress(play, name: "Start Orbit")
            _ = try waitFor("active keyboard controls in Orbit") {
                first(in: orbit) { text in
                    ["AXValue", "AXTitle", "AXDescription"].contains {
                        (value(text, $0) as? String)?.hasPrefix("WASD ") == true
                    }
                }
            }
            try report.note("Orbit showed active keyboard controls. Event posting unavailable.")
        }
        try finishProduct(orbit, editor: host, close: true)

        // Closing Run returns the preview to the editor. AXPress invokes
        // the SwiftUI action without sending a mouse-down to the viewport.
        try button(.begin, in: host)()
        _ = try locate("Click to use the keyboard", in: host)
        try report.note("Inline Orbit left keyboard focus with the editor.")
        let stop = try waitFor("inline Orbit Stop") {
            first(in: host) { value($0, "AXIdentifier") as? String == "stop-live-preview" }
        }
        try axPress(stop, name: "Stop live preview")
        _ = try button(.live, in: host)
    }

    // Start with no evaluator and no inline preview. Keep the original AX
    // window throughout, including across a second (unsuccessful) Run.
    func checkAirborneRun(_ client: Desktop, editor host: AXUIElement) throws -> AXUIElement {
        try setPreview(visible: false)
        let orbit = try runSelectedProduct(title: "Orbit", editor: host)
        func pause() throws {
            _ = try locate("IN FLIGHT", in: orbit)
            try button(.pause, in: orbit)()
            _ = try button(.resumeFlight, in: orbit)
        }
        func resume() throws {
            try focus(orbit)
            try button(.resumeFlight, in: orbit)()
            _ = try locate("IN FLIGHT", in: orbit)
        }
        func jump(_ revision: String, calls: Int = 1, last: Float) throws {
            try button(.jump, in: orbit)()
            try verify(client, revision: revision, calls: calls, last: last)
            try pause()
        }

        try focus(orbit)
        _ = try waitFor("original Orbit title") { find(.begin, in: orbit) ?? find(.resume, in: orbit) }
        // An earlier inline game may have saved a checkpoint.
        if find(.resume, in: orbit) != nil { try button(.flights, in: orbit)() }
        let stock = try client.inspect(fixture.original, samples: [0, 0])
        try verify(client, revision: stock, calls: 0, last: nil)
        try button(.begin, in: orbit)()
        _ = try locate("MEADOW", in: orbit)
        try jump(stock, last: 0)
        try report.note("Run with Preview hidden. Jump returned 0 on Meadow. Paused in flight.")

        try focus(host)
        try replace(fixture.original, with: fixture.burst, in: host)
        let burst = try client.inspect(fixture.burst, samples: [0, 4])
        try expectDisk(fixture.installed, fixture.burst, in: fixture)
        try verify(client, revision: burst, calls: 0, last: nil)
        try resume()
        try jump(burst, last: 4)
        try report.note("Edited Gravity.swift in the editor. Resume and one Jump in the same window returned 4.")

        try focus(host)
        try replace(fixture.burst, with: fixture.broken, in: host)
        _ = try client.inspect(fixture.broken, samples: [0, 4], rejected: burst)
        try verify(client, revision: burst, calls: 1, last: 4)
        try axPress(menuItem("Run"), name: "Run broken Gravity.swift")
        let done = try waitFor("Gravity.swift build diagnostics on the editor", seconds: 25) {
            // AppKit can expose a sheet as a child of its parent window.
            for root in (value(host, "AXSheets") as? [AXUIElement] ?? []) + [host] {
                guard let done = find(.done, in: root) else { continue }
                let diagnostic = first(in: root) { item in
                    ["AXValue", "AXTitle", "AXDescription"].contains {
                        guard let text = value(item, $0) as? String else { return false }
                        let words = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
                        return words.count == 2 && words.first == "Gravity.swift"
                    }
                }
                if diagnostic != nil { return done }
            }
            return nil
        }
        try axPress(done, name: "Dismiss failed Run")
        try focus(host)
        // Run temporarily detaches the editor. Get the new scoped revision
        // and counter before measuring the next call to the retained worker.
        let page = try client.call("inspect")
        guard let status = page["liveFunction"] as? Object,
              let retained = status["installedRevision"] as? String, let count = status["calls"] as? Int
        else { throw Failure("Run lost the last good gravity function") }
        _ = try client.inspect(fixture.broken, samples: [0, 4], rejected: retained)
        try resume()
        try jump(retained, calls: count + 1, last: 4)
        try report.note("Run showed Gravity.swift diagnostics. The original paused flight resumed and Jump still returned 4.")

        try focus(host)
        try undo()
        let restored = try client.inspect(fixture.burst, samples: [0, 4])
        try verify(client, revision: restored, calls: 0, last: nil)
        try resume()
        try jump(restored, last: 4)
        // Submit the authorized edit between two airborne observations.
        // Pause for compilation so a slow worker cannot turn this into a landing.
        let repaired = fixture.burst.replacingOccurrences(of: "airborne * 4.0", with: "airborne * 2.0")
        try resume()
        _ = try client.call("replace_source", ["revision": restored, "source": repaired])
        try pause()
        let updated = try client.inspect(repaired, samples: [0, 2])
        try verify(client, revision: updated, calls: 0, last: nil)
        try resume()
        try jump(updated, last: 2)
        try report.note("Undo restored 4. A preview-authorized MCP edit while flying changed the next Jump to 2.")

        try focus(host)
        _ = try client.call("replace_source", ["revision": updated, "source": fixture.original])
        _ = try client.inspect(fixture.original, samples: [0, 0])
        try expectDisk(fixture.installed, fixture.original, in: fixture)
        try setPreview(visible: true)
        return orbit
    }

    func checkRunOwnership(_ orbit: AXUIElement, editor host: AXUIElement, client: Desktop) throws -> AXUIElement {
        func detached(_ window: AXUIElement) -> AXUIElement? {
            first(in: window) { value($0, "AXIdentifier") as? String == "detached-orbit-run" }
        }
        func checkAttached(_ window: AXUIElement) throws {
            try focus(window)
            let toggle = try waitFor("Orbit inspector button") {
                first(in: window) { value($0, "AXIdentifier") as? String == "show-inspector" }
            }
            try axPress(toggle, name: "Show Inspector")
            _ = try locate("Focus on planet", in: window)
            guard detached(window) == nil else { throw Failure("New Orbit run appeared detached") }
            try focus(host)
        }

        try checkAttached(orbit)
        try openPackage(fixture.examples)
        let manifest = try String(contentsOf: fixture.examples.appendingPathComponent("Package.swift"), encoding: .utf8)
        _ = try editor(manifest, in: host)
        _ = try waitFor("detached notice in the original inspector") { detached(orbit) }
        try openPackage(fixture.orbit)
        _ = try editor(fixture.original, in: host)
        _ = try button(.live, in: host)
        _ = try editing(client, file: "Gravity.swift", source: fixture.original)
        guard detached(orbit) != nil, find(.resumeFlight, in: orbit) != nil else {
            throw Failure("Reopening Orbit lost or reattached the paused flight")
        }

        let replacement = try runSelectedProduct(title: "Orbit", editor: host, replacing: orbit)
        try checkAttached(replacement)
        try report.note("The paused Run stayed detached through Examples and back. Only a fresh Run replaced it.")
        return replacement
    }

    func checkInlineStop(_ client: Desktop) throws {
        let source = try editor(fixture.original)
        guard let owner = value(source, "AXWindow"), CFGetTypeID(owner) == AXUIElementGetTypeID()
        else { throw Failure("Cannot identify the Gravity.swift editor window") }
        let host = owner as! AXUIElement
        func inline(_ id: String) -> AXUIElement? {
            first(in: host) { value($0, "AXIdentifier") as? String == id }
        }
        func title(in window: AXUIElement) -> AXUIElement? {
            find(.begin, in: window) ?? find(.resume, in: window)
        }

        func stopInline(_ orbit: AXUIElement) throws -> String {
            try focus(host)
            _ = try waitFor("Show Running Orbit in the editor") { inline("show-running-orbit") }
            // The toolbar's Stop and the inline Stop have the same label. Only
            // the latter exercises disposal of the live gravity evaluator.
            let stop = try waitFor("inline Orbit Stop") { inline("stop-live-preview") }
            try report.note("Show Running Orbit is visible. Pressing Stop in the live gravity row.")
            try axPress(stop, name: "Stop live preview")
            try waitForClose(orbit, editor: host)
            _ = try button(.live, in: host)
            let idle = try editing(client, file: "Gravity.swift", source: fixture.original)
            try report.note("Inline Stop closed the Orbit window and detached live gravity from Gravity.swift.")
            return idle
        }

        _ = try button(.jump, in: host)
        let orbit = try runSelectedProduct(title: "Orbit", editor: host)
        _ = try waitFor("Orbit title in the separate window") { title(in: orbit) }
        _ = try stopInline(orbit)
        let edited = try checkAirborneRun(client, editor: host)
        let replacement = try checkRunOwnership(edited, editor: host, client: client)
        let idle = try stopInline(replacement)

        try button(.live, in: host)()
        let play = try waitFor("restarted Orbit title inside the editor") { title(in: host) }
        guard inline("show-running-orbit") == nil else { throw Failure("Stale Show Running Orbit after restart") }
        let fresh = try client.inspect(fixture.original, samples: [0, 0])
        guard fresh != idle else { throw Failure("Start Live Preview reused the idle attachment") }
        try verify(client, revision: fresh, calls: 0, last: nil)
        try axPress(play, name: "Start inline flight")
        try button(.jump, in: host)()
        try verify(client, revision: fresh, calls: 1, last: 0)
        try report.note("Start Live Preview restored the inline game. Jump reached its fresh gravity evaluator.")
    }

    func steer(_ game: AXUIElement) throws {
        guard let origin = value(game, "AXPosition"), CFGetTypeID(origin) == AXValueGetTypeID(),
              let size = value(game, "AXSize"), CFGetTypeID(size) == AXValueGetTypeID()
        else { throw Failure("No Slalom playfield bounds") }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(origin as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 300, extent.height > 300 else { throw Failure("Invalid Slalom playfield bounds") }
        let frame = CGRect(origin: point, size: extent)
        let middle = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.8)
        // The 360×600 slope is centered below a title bar. Gate two is
        // 78 points to the right of gate one with 46 points of tolerance.
        let scale = min(frame.width / 360, (frame.height - 50) / 600)
        let right = CGPoint(x: middle.x + 78 * scale, y: middle.y)
        func mouse(_ type: CGEventType, _ point: CGPoint) throws {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                      mouseButton: .left) else { throw Failure("Cannot create steering event") }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            var hit: AXUIElement?
            var pid: pid_t = -1
            guard process.isRunning, value(app, "AXFrontmost") as? Bool == true,
                  AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
                      Float(point.x), Float(point.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &pid) == .success, pid == process.processIdentifier else {
                throw Failure("Slalom must own the visible steering point")
            }
            event.post(tap: .cghidEventTap)
        }
        try mouse(.mouseMoved, middle)
        usleep(20_000)
        try mouse(.leftMouseDown, middle)
        defer { try? mouse(.leftMouseUp, right) }
        usleep(30_000)
        try mouse(.leftMouseDragged, right)
        _ = try locate("Gates 2", in: game)
    }

    func checkSamples() throws {
        let hold = ProcessInfo.processInfo.environment["SHAKER_SAMPLE_HOLD_SECONDS"] ?? "0"
        guard let seconds = Int(hold), (0...15).contains(seconds)
        else { throw Failure("SHAKER_SAMPLE_HOLD_SECONDS must be 0…15") }
        func checkpoint(_ name: String) throws {
            try report.note(name + (seconds == 0 ? "" : " Holding for \(seconds) s."))
            if seconds > 0 { Thread.sleep(forTimeInterval: Double(seconds)) }
        }
        _ = try editor(fixture.original)
        // A short window may virtualize the row below the expanded Orbit tree.
        // The File menu invokes the same package selection in that case.
        do { try select("Examples") }
        catch {
            try report.note("Examples row unavailable. Selecting File > Examples > Show Examples.")
            try axPress(menuItem("Show Examples"), name: "Show Examples")
        }
        let source = try String(contentsOf: fixture.examples.appendingPathComponent("Package.swift"), encoding: .utf8)
        let field = try editor(source)
        guard let owner = value(field, "AXWindow"), CFGetTypeID(owner) == AXUIElementGetTypeID()
        else { throw Failure("Cannot identify the package editor window") }
        let host = owner as! AXUIElement
        try setPreview(visible: false)
        let game = try launchProduct("Slalom", title: "Slalom", editor: host)
        let start = try button(.start, in: game)
        try checkpoint("Slalom is ready.")
        try start()
        let retry = try button(.retryRun, in: game)
        _ = try locate("Gates 1", in: game)
        try report.note("Slalom missed the second gate without steering.")
        try retry()
        _ = try locate("Gates 0", in: game)
        _ = try locate("Gates 1", in: game)
        try steer(game)
        try checkpoint("A rightward drag cleared gate two.")
        try finishProduct(game, editor: host, close: true)

        let room = try launchProduct("ReadingRoom", title: "Reading Room", editor: host)
        _ = try locate("Armchair, lamp, table and porcelain vase", in: room)
        if let push = find(.push, in: room) {
            _ = AXUIElementPerformAction(push, "AXScrollToVisible" as CFString)
        }
        func time(_ seconds: Double) throws {
            _ = try waitFor("Reading Room time near \(seconds) s") {
                first(in: room) { item in
                    guard let text = value(item, "AXValue") as? String, text.hasSuffix(" s"),
                          let time = Double(text.dropLast(2).replacingOccurrences(of: ",", with: "."))
                    else { return false }
                    return abs(time - seconds) < 0.01
                }
            }
        }
        try time(0)
        try checkpoint("Reading Room rendered its image at rest.")
        try button(.push, in: room)()
        try time(135.0 / 120)
        try checkpoint("Push vase moved the Reading Room timeline to 1.125 s (rounded on screen).")
        try button(.reset, in: room)()
        try time(0)
        try finishProduct(room, editor: host, close: false)
        try axPress(menuItem("Show Preview"), name: "Show Preview")
        _ = try menuItem("Hide Preview")
        _ = try editor(source)
        try requireDisabled(fixture)
        try report.note("PASS. Slalom steering, Push vase, Reset, Close and Stop. The editor stayed open and MCP stayed off.")
    }
}

// The client never invokes the function. These counts can only advance
// when the running, linked product actually evaluates a Jump input.
private func verify(_ client: Desktop, revision: String, calls: Int, last: Float?) throws {
    let until = Date().addingTimeInterval(4)
    repeat {
        let document = try client.call("inspect")
        guard let status = document["liveFunction"] as? Object, status["installedRevision"] as? String == revision,
              let count = status["calls"] as? Int else { throw Failure("Expected the same live generation and counter") }
        if count == calls {
            let value = status["lastValue"] as? Float
            let expected: [Float?] = calls > 0 && last == nil ? [0, 4] : [last]
            if expected.contains(value) { return }
            throw Failure("Unexpected result on gameplay call \(calls)")
        }
        guard count < calls else { throw Failure("Unexpected extra gameplay calls") }
        usleep(20_000)
    } while Date() < until
    throw Failure("No gameplay call \(calls) after Jump")
}

private func listener(_ fixture: Fixture, running: Bool) throws {
    // Only the non-secret presence marker is checked. The helper handles
    // the connection on its own.
    let ready = fixture.home.appendingPathComponent("Library/Application Support/ShakerAgent/session.clients")
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: ready.path) == running { return }
        usleep(50_000)
    }
    throw Failure("Expected desktop listener running = \(running)")
}

private func exercise(_ ui: Controls, fixture: Fixture, report: Report) throws {
    try report.note("Driving the launched Shaker window via \(fixture.mode).")
    if !CGPreflightScreenCaptureAccess() { try report.note("No screen capture permission. Text proof only.") }
    try ui.button(.live, seconds: 25)()
    _ = try ui.button(.begin, seconds: 25)
    try ui.picture("01-title")
    try requireDisabled(fixture)
    try ui.setup()
    let allow = try ui.button(.grant)
    var revoke = true
    defer {
        if revoke {
            if let turnOff = try? ui.button(.disable, seconds: 1) { try? turnOff() }
            else { try? ui.disconnect() }
        }
    }
    try allow()
    try ui.closeSettings()
    try listener(fixture, running: true)
    let client = try Desktop(fixture.binary, home: fixture.home)
    defer { client.close() }
    try client.connect()
    let initial = try client.inspect(fixture.original, samples: [0, 0])
    try verify(client, revision: initial, calls: 0, last: nil)
    try report.note("Settings granted editing and preview. Original Gravity.swift active with no calls.")
    try ui.button(.begin)()
    _ = try ui.button(.jump)
    let start = ProcessInfo.processInfo.systemUptime
    _ = try client.call("replace_source", ["revision": initial, "source": fixture.burst])
    let installed = try client.inspect(fixture.burst, samples: [0, 4])
    let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
    try expectDisk(fixture.installed, fixture.burst, in: fixture)
    try verify(client, revision: installed, calls: 0, last: nil)
    try report.note(String(format: "Live edit. FTLS %.3f ms, prepared %.3f ms, observed %.1f ms.",
                           client.compileMS, client.prepareMS, elapsed))
    _ = try client.call("replace_source", ["revision": initial, "source": "stale"], denied: true)
    let jump = try ui.button(.jump)
    try jump()
    try verify(client, revision: installed, calls: 1, last: 0)
    usleep(220_000)
    try jump()
    try verify(client, revision: installed, calls: 2, last: 4)
    try report.note("Jump from surface returned 0. Midair Jump returned 4. Stale edit refused.")
    try ui.picture("02-burst")
    _ = try client.call("replace_source", ["revision": installed, "source": fixture.broken])
    _ = try client.inspect(fixture.broken, samples: [0, 4], rejected: installed)
    try verify(client, revision: installed, calls: 2, last: 4)
    try ui.button(.jump)()
    try verify(client, revision: installed, calls: 3, last: nil)
    try report.note("Broken Swift reported a diagnostic. Third Jump still used the installed burst.")
    try ui.picture("03-last-good")
    try ui.undo()
    let restored = try client.inspect(fixture.burst, samples: [0, 4])
    try verify(client, revision: restored, calls: 0, last: nil)
    if fixture.mode == "--ax" {
        let compile = client.compileMS, prepare = client.prepareMS
        try ui.select("OpeningSettings.swift")
        _ = try editing(client, file: "OpeningSettings.swift", source: fixture.catalog?.files[OrbitFixture.settings])
        try ui.select("Gravity.swift")
        _ = try ui.editor(fixture.burst)
        _ = try ui.button(.jump)
        let reattached = try client.inspect(fixture.burst, samples: [0, 4])
        guard reattached != restored else { throw Failure("Browsing reused the old attachment") }
        _ = try client.call("replace_source", ["revision": restored, "source": "stale"], denied: true)
        // Wait beyond the normal debounce. A second preparation could
        // otherwise finish after we sampled the still-running version.
        usleep(600_000)
        guard try client.inspect(fixture.burst, samples: [0, 4]) == reattached,
              client.compileMS == compile, client.prepareMS == prepare else {
            throw Failure("Browsing unchanged source rebuilt the live function")
        }
        try verify(client, revision: reattached, calls: 0, last: nil)
        try report.note("Browsing OpeningSettings and back kept the live generation and refused the previous attachment.")
    }
    try ui.undo()
    let reverted = try client.inspect(fixture.original, samples: [0, 0])
    try verify(client, revision: reverted, calls: 0, last: nil)
    try ui.button(.jump)()
    try verify(client, revision: reverted, calls: 1, last: 0)
    try report.note("Undo restored the valid edit, then the original. Flight still accepted Jump.")
    try ui.picture("04-undo")
    if fixture.mode == "--ax" { try ui.checkInlineStop(client) }
    try ui.disconnect()
    revoke = false
}

private func editing(_ client: Desktop, file: String, source: String? = nil) throws -> String {
    let until = Date().addingTimeInterval(5)
    repeat {
        if let page = try? client.call("inspect"), page["file"] as? String == file {
            guard page["liveFunction"] == nil, page["active"] == nil,
                  source == nil || page["source"] as? String == source,
                  let revision = page["revision"] as? String else {
                throw Failure("Unexpected editing-only state for \(file)")
            }
            return revision
        }
        usleep(50_000)
    } while Date() < until
    throw Failure("No editing-only attachment to \(file)")
}

private func expectDisk(_ file: URL, _ source: String, in fixture: Fixture, seconds: Double = 5) throws {
    let root = fixture.home.resolvingSymlinksInPath().path + "/"
    let until = Date().addingTimeInterval(seconds)
    repeat {
        guard file.resolvingSymlinksInPath().path.hasPrefix(root),
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure("Unexpected test file location")
        }
        if try Data(contentsOf: file) == Data(source.utf8) { return }
        usleep(30_000)
    } while Date() < until
    throw Failure("Unexpected disk contents for \(file.lastPathComponent)")
}

private func recovery(_ source: String, in fixture: Fixture) throws {
    let folder = fixture.support.appendingPathComponent("Shaker Backups/Before Autosave")
    guard folder.resolvingSymlinksInPath().path.hasPrefix(fixture.home.resolvingSymlinksInPath().path + "/") else {
        throw Failure("Unexpected recovery directory")
    }
    let copies = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    for copy in copies where copy.pathExtension == "swift" {
        guard copy.resolvingSymlinksInPath().deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path,
              try copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure("Unexpected recovery file")
        }
        if try Data(contentsOf: copy) == Data(source.utf8) { return }
    }
    throw Failure("Missing original bytes in Before Autosave")
}

// Only a successful Quit menu command or an actual window close counts.
// A terminated test process and a previously completed save prove neither.
private func checkQuit(_ ui: Controls, fixture: Fixture, report: Report) throws {
    _ = try ui.button(.live, seconds: 25)
    try ui.checkRunFocus()
    let gravity = fixture.installed
    let settings = gravity.deletingLastPathComponent().appendingPathComponent("OpeningSettings.swift")
    let opening = try String(contentsOf: settings, encoding: .utf8)
    try expectDisk(gravity, fixture.original, in: fixture)
    try expectDisk(settings, opening, in: fixture)
    let typed = "\n// Edited in the source view."
    let saved = fixture.original + typed
    try ui.append(typed, to: fixture.original)
    try expectDisk(gravity, saved, in: fixture)
    try recovery(fixture.original, in: fixture)
    try report.note("Typing autosaved the edit and kept a recovery copy of the original.")

    // The editor must respect file permissions even in a writable directory.
    let files = FileManager.default
    let permissions = try files.attributesOfItem(atPath: gravity.path)[.posixPermissions]
    guard let permissions else { throw Failure("Could not read Gravity.swift permissions") }
    try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: gravity.path)
    defer { try? files.setAttributes([.posixPermissions: permissions], ofItemAtPath: gravity.path) }
    let blocked = "\n// Save me after fixing permissions."
    let held = saved + blocked
    try ui.append(blocked, to: saved)
    _ = try ui.button(.retry)
    for (request, choice) in [(Controls.Request.close, Controls.Answer.cancel), (.quit, .cancel), (.quit, .failedSave)] {
        try ui.request(request, failure: choice)
        _ = try ui.editor(held)
        try expectDisk(gravity, saved, in: fixture, seconds: 0)
        try report.note("Read-only \(request) → \(choice) kept the edit open and the saved bytes intact.")
    }
    let retry = try ui.button(.retry)
    try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: gravity.path)
    do { try retry() } catch {
        // Recovery can race the Retry button after permissions are fixed.
        try expectDisk(gravity, held, in: fixture, seconds: 0)
    }
    try expectDisk(gravity, held, in: fixture)
    try recovery(fixture.original, in: fixture)
    try report.note("Restoring write permission saved the preserved source and kept the original backup.")

    let switching = "\n// Before switching files."
    try ui.select("OpeningSettings.swift") {
        try ui.append(switching, to: held)
        try expectDisk(gravity, held, in: fixture, seconds: 0)
    }
    _ = try ui.editor(opening)
    try expectDisk(gravity, held + switching, in: fixture, seconds: 0)
    try report.note("Switching documents flushed the pending source edit.")

    let quitting = "\n// Last edit before Quit."
    try ui.request(.quit) {
        try ui.append(quitting, to: opening)
        try expectDisk(settings, opening, in: fixture, seconds: 0)
    }
    try expectDisk(settings, opening + quitting, in: fixture, seconds: 0)
    try recovery(opening, in: fixture)
    try report.note("Quit silently flushed the last edit to OpeningSettings.swift and exited normally.")

    let next = try launch(fixture.binary, [], home: fixture.home)
    defer { stop(next) }
    let reopened = Controls(next, fixture: fixture, report: report)
    try reopened.activate()
    let before = held + switching
    _ = try reopened.editor(before)
    _ = try reopened.button(.live)
    let closing = "\n// Last edit before Close."
    try reopened.request(.close) {
        try reopened.append(closing, to: before)
        try expectDisk(gravity, before, in: fixture, seconds: 0)
    }
    try expectDisk(gravity, before + closing, in: fixture, seconds: 0)
    try expectDisk(settings, opening + quitting, in: fixture, seconds: 0)
    try recovery(before, in: fixture)
    try requireDisabled(fixture)
    try report.note("PASS. Autosave, recovery, read-only failure, file switch, Quit and Close.")
}

// An edit-only grant may persist a file, but it cannot turn the saved
// contents into a preview by switching projects, disconnecting or relaunching.
private func checkConsent(_ ui: Controls, fixture: Fixture, report: Report) throws {
    _ = try ui.editor(fixture.original)
    _ = try ui.button(.live)
    try requireDisabled(fixture)
    try ui.setup()
    _ = try ui.locate("Shaker now autosaves edits. Allow access again to reconnect your agent.")
    try report.note("Previous draft-only grant was recognized and could not start MCP.")
    try ui.button(.editOnly)()
    try ui.closeSettings()
    try listener(fixture, running: true)
    let original = try Desktop(fixture.binary, home: fixture.home)
    defer { original.close() }
    try original.connect(preview: false)
    let prior = try editing(original, file: "Gravity.swift", source: fixture.original)
    try report.note("Editing-only grant exposed just inspect and replace_source. No live results.")
    original.close()
    try ui.request(.quit)
    try requireDisabled(fixture)

    let next = try launch(fixture.binary, [], home: fixture.home)
    defer { stop(next) }
    let resumed = Controls(next, fixture: fixture, report: report)
    try resumed.activate()
    _ = try resumed.editor(fixture.original)
    try listener(fixture, running: true)
    let editingOnly = try Desktop(fixture.binary, home: fixture.home)
    defer { editingOnly.close() }
    try editingOnly.connect(preview: false)
    let current = try editing(editingOnly, file: "Gravity.swift", source: fixture.original)
    guard current != prior else { throw Failure("Reused a revision from a previous launch") }
    _ = try editingOnly.call("replace_source", ["revision": prior, "source": "stale"], denied: true)
    try report.note("Relaunch restored editing only and refused the prior attachment.")
    try resumed.button(.live)()
    _ = try resumed.locate("Air 0.0")
    // Starting a preview can replace the visible file's MCP attachment.
    let revision = try editing(editingOnly, file: "Gravity.swift", source: fixture.original)
    _ = try editingOnly.call("replace_source", ["revision": revision, "source": fixture.burst])
    let pending = try editing(editingOnly, file: "Gravity.swift", source: fixture.burst)
    try expectDisk(fixture.installed, fixture.burst, in: fixture)
    try recovery(fixture.original, in: fixture)
    try resumed.select("OpeningSettings.swift")
    _ = try editing(editingOnly, file: "OpeningSettings.swift")
    _ = try editingOnly.call("replace_source", ["revision": pending, "source": "stale"], denied: true)
    try resumed.disconnect()
    editingOnly.close()
    try resumed.select("Gravity.swift")
    _ = try resumed.editor(fixture.burst)
    _ = try resumed.button(.apply)
    _ = try resumed.locate("Air 0.0")
    try report.note("MCP saved the burst and backed up the original. Switching files and disconnecting left it pending.")

    let manifest = try String(contentsOf: fixture.examples.appendingPathComponent("Package.swift"), encoding: .utf8)
    try resumed.openPackage(fixture.examples)
    _ = try resumed.editor(manifest)
    try resumed.openPackage(fixture.orbit)
    _ = try resumed.editor(fixture.burst)
    _ = try resumed.button(.live)
    try requireDisabled(fixture)
    try report.note("File > Examples switched to Examples and back to Orbit without authorizing the saved edit.")
    try resumed.request(.quit)

    let final = try launch(fixture.binary, [], home: fixture.home)
    defer { stop(final) }
    let reopened = Controls(final, fixture: fixture, report: report)
    try reopened.activate()
    _ = try reopened.editor(fixture.burst)
    _ = try reopened.button(.live)
    try requireDisabled(fixture)
    try reopened.setup()
    try reopened.button(.grant)()
    try reopened.closeSettings()
    try listener(fixture, running: true)
    let preview = try Desktop(fixture.binary, home: fixture.home)
    defer { preview.close() }
    try preview.connect()
    // Wait past both the typing debounce and a normal live compilation.
    // Restoring a file and granting access must not start a preview.
    for _ in 0..<10 {
        let page = try preview.call("inspect")
        guard page["file"] as? String == "Gravity.swift", page["source"] as? String == fixture.burst,
              page["liveFunction"] == nil, page["active"] == nil else {
            throw Failure("Unapproved autosaved edit ran after reopen or permission change")
        }
        usleep(100_000)
    }
    try report.note("Relaunch and a new preview grant left the saved source awaiting review.")
    try reopened.button(.live)()
    _ = try reopened.locate("Air 4.0")
    try report.note("Start Live Preview ran the reviewed gravity source. Waiting for the MCP samples.")
    let applied = try preview.inspect(fixture.burst, samples: [0, 4])
    _ = try preview.call("replace_source", ["revision": applied, "source": fixture.original])
    _ = try preview.inspect(fixture.original, samples: [0, 0])
    try expectDisk(fixture.installed, fixture.original, in: fixture)
    try reopened.undo()
    _ = try preview.inspect(fixture.burst, samples: [0, 4])
    try expectDisk(fixture.installed, fixture.burst, in: fixture)
    try reopened.undo(redo: true)
    _ = try preview.inspect(fixture.original, samples: [0, 0])
    try expectDisk(fixture.installed, fixture.original, in: fixture)
    try reopened.disconnect()
    preview.close()
    try reopened.request(.quit)

    let check = try launch(fixture.binary, [], home: fixture.home)
    defer { stop(check) }
    let disconnected = Controls(check, fixture: fixture, report: report)
    try disconnected.activate()
    _ = try disconnected.editor(fixture.original)
    _ = try disconnected.button(.live)
    try disconnected.setup()
    _ = try disconnected.button(.editOnly)
    try requireDisabled(fixture)
    try report.note("PASS. Legacy grant refused, edit-only autosave held until Start Live Preview, Undo and Redo persisted, access revoked.")
}
#endif
