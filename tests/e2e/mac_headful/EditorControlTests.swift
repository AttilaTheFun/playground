import AppKit
import Foundation
import IsomerHeadless
import XCTest

extension HeadlessApp {
    // Isomer executes each command on the main actor. A synchronous call
    // from a main-actor task would wait for that same task to relinquish it.
    // Use the driver's off-main entry point, including for the first read.
    func readControls() async throws -> HeadlessScreen {
        try await Task.detached { try self.screen() }.value
    }

    func click(_ id: String) async throws {
        _ = try await Task.detached { try self.tap(id) }.value
    }

    func choose(_ id: String, _ option: String) async throws {
        _ = try await Task.detached { try self.select(id, option) }.value
    }

    /// Hosted XCTest and SwiftUI share the main executor. Yield it between
    /// reads so the scene can open and a pending document can be indexed.
    @MainActor @discardableResult
    func visible(_ text: String, timeout: Double = 30) async throws -> HeadlessScreen {
        let deadline = ContinuousClock.now + .seconds(timeout)
        repeat {
            let snapshot = try await readControls()
            if snapshot.shows(text) || snapshot.elements.contains(where: {
                $0.id == text || $0.label.contains(text) || $0.value?.contains(text) == true
            }) { return snapshot }
            if ContinuousClock.now >= deadline {
                throw MissingControl(description: "Missing \(text) among \(snapshot.elements.count) controls")
            }
            try await Task.sleep(for: .milliseconds(100))
        } while true
    }
}

private struct MissingControl: Error, CustomStringConvertible {
    let description: String
}

/// Keep a bounded trace of test-owned labels. Do not capture screen content,
/// source text, arguments or user paths in the failure artifact.
@MainActor private final class EditorSteps {
    private let start = ContinuousClock.now
    private var last = ContinuousClock.now
    private var lines = ""
    private(set) var step = "launch"

    func begin(_ name: String) {
        let now = ContinuousClock.now
        func milliseconds(_ duration: Duration) -> Int64 {
            let parts = duration.components
            return parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000
        }
        let line = "[editor] \(milliseconds(now - start)) ms, \(step) \(milliseconds(now - last)) ms -> \(name)\n"
        FileHandle.standardError.write(Data(line.utf8))
        lines += line
        step = name
        last = now
        let root = Bundle.main.bundleURL.deletingLastPathComponent()
        // Diagnostics cannot replace the actual failure if the disk is full.
        try? Data(lines.utf8).write(to: root.appendingPathComponent("Steps.log"), options: .atomic)
    }
}

final class EditorControlTests: XCTestCase {
    @MainActor func testInstalledPackageNavigation() async {
        let steps = EditorSteps()
        do {
            try await exercise(steps)
            steps.begin("receipt")
            guard let nonce = ProcessInfo.processInfo.environment["SHAKER_EDITOR_TEST_RUN"],
                  UUID(uuidString: nonce) != nil else { throw MissingControl(description: "Missing test run identifier") }
            let root = Bundle.main.bundleURL.deletingLastPathComponent()
            try Data(nonce.utf8).write(to: root.appendingPathComponent("Completed"), options: .withoutOverwriting)
            steps.begin("complete")
        } catch {
            let failed = steps.step
            steps.begin("failed")
            // Report every error here, before XCTest bridges it to NSError.
            let message = "Editor step \(failed) threw \(String(reflecting: type(of: error))) — \(String(reflecting: error))"
            FileHandle.standardError.write(Data((message + "\n").utf8))
            XCTFail(message)
        }
    }

    @MainActor private func exercise(_ steps: EditorSteps) async throws {
        steps.begin("open workspace")
        // The hosted test may start before the first NSWindow is on screen.
        // Give SwiftUI time to mount the view before the driver's first read.
        // A macOS test-without-building launch starts in the background.
        // This disposable host needs regular app activation for real key events.
        NSApp.setActivationPolicy(.regular)
        func perform(_ title: String, in menu: NSMenu) -> Bool {
            menu.update()
            for (index, item) in menu.items.enumerated() {
                if item.title == title, item.isEnabled {
                    menu.performActionForItem(at: index)
                    return true
                }
                if let sub = item.submenu, perform(title, in: sub) { return true }
            }
            return false
        }
        let ready = ContinuousClock.now
        var requested = false
        while !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            if !requested, ContinuousClock.now - ready > .seconds(2), let menu = NSApp.mainMenu {
                requested = perform("Open Editor Workspace", in: menu)
            }
            guard ContinuousClock.now - ready < .seconds(15) else {
                throw MissingControl(description: "No SwiftUI window at launch. File action available: \(requested)")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        steps.begin("activate workspace")
        let windows = NSApp.windows.filter { $0.canBecomeMain && !$0.isMiniaturized }
        if let window = windows.first(where: { $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
            // A headful test launched by XCTest is a background process.
            // Ask AppKit to foreground this host before attempting menu keys.
            NSApp.activate(ignoringOtherApps: true)
            let until = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < until && !window.isKeyWindow {
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        steps.begin("connect local driver")
        let app = try await Task.detached { try HeadlessApp.hosted() }.value
        app.commandTimeout = 30

        // A fresh desktop workspace opens the first registered package.
        // Require its actual editor buffer, not a matching sidebar label.
        func product(_ name: String, source: String) async throws {
            steps.begin("source \(name)")
            let screen = try await app.visible(source, timeout: 30)
            XCTAssertTrue(screen.elements.contains {
                $0.role == "textField" && $0.value?.contains(source) == true
            }, "Expected \(source) in the native source editor")
            XCTAssertTrue(screen.elements.contains {
                $0.role == "picker" && $0.value == name
            }, "Expected \(name) in the package product picker")
            XCTAssertNil(screen.element("stop-product"))
        }

        func navigator(_ option: String) async throws {
            steps.begin("sidebar \(option)")
            let screen = try await app.readControls()
            if let control = screen.elements.first(where: {
                $0.role == "segmented" && $0.options.contains("Content") && $0.options.contains("Files")
            }) {
                try await app.choose(control.name, option)
            } else {
                // AppKit also represents individual segments as radio buttons.
                try await app.click(option)
            }
        }

        if let nonce = ProcessInfo.processInfo.environment["SHAKER_EDITOR_TEST_COMMAND"] {
            steps.begin("local command")
            let root = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
            let check = try JSONDecoder().decode(CommandCheck.self,
                from: Data(contentsOf: root.appendingPathComponent("CommandCheck.json")))
            try await check.exercise(app, root: root, nonce: nonce, navigate: navigator)
            return
        }

        steps.begin("open Examples")
        try await app.visible("Examples", timeout: 30)
        // First launch shows the document gallery. Even the initially
        // selected product opens its source only after a deliberate click.
        steps.begin("open gallery")
        try await app.visible("Documents", timeout: 30)
        steps.begin("select 2048")
        try await app.click("content-product-2048")
        try await product("2048", source: "struct Game2048App")
        steps.begin("find Date Planner")
        try await app.visible("Date Planner", timeout: 30)
        steps.begin("select Date Planner")
        try await app.click("content-product-DatePlanner")
        try await product("DatePlanner", source: "struct DatePlannerApp")

        try await navigator("Files")
        steps.begin("find manifest")
        try await app.visible("Package.swift", timeout: 15)
        let files = try await app.visible("App.swift", timeout: 15)
        XCTAssertNil(files.element("content-product-DatePlanner"))
        XCTAssertTrue(files.shows("DatePlanner") || files.element("item-Sources/DatePlanner") != nil)
        try await product("DatePlanner", source: "struct DatePlannerApp")
        try await navigator("Content")
        steps.begin("reopen gallery")
        let gallery = try await app.visible("Documents", timeout: 15)
        XCTAssertTrue(gallery.elements.contains { $0.role == "picker" && $0.value == "DatePlanner" })
        steps.begin("select Date Planner")
        try await app.click("content-product-DatePlanner")
        try await product("DatePlanner", source: "struct DatePlannerApp")
        steps.begin("select 2048")
        try await app.click("content-product-2048")
        try await product("2048", source: "struct Game2048App")
        steps.begin("keyboard navigation")
        try await KeyboardCheck.exercise { steps.begin($0) }
        try await product("2048", source: "struct Game2048App")
        steps.begin("audio editing")
        try await AudioCheck.exercise(app) {
            guard let menu = NSApp.mainMenu, perform("Open Test Album", in: menu)
            else { throw MissingControl(description: "No test album command") }
        }
        steps.begin("slide editing")
        try await DeckCheck.exercise(app) {
            guard let menu = NSApp.mainMenu, perform("Open Test Deck", in: menu)
            else { throw MissingControl(description: "No test deck command") }
        }
        steps.begin("document editing")
        try await OfficeCheck.document(app) {
            guard let menu = NSApp.mainMenu, perform("Open Test Document", in: menu)
            else { throw MissingControl(description: "No test document command") }
        }
        steps.begin("spreadsheet editing")
        try await OfficeCheck.spreadsheet(app) {
            guard let menu = NSApp.mainMenu, perform("Open Test Spreadsheet", in: menu)
            else { throw MissingControl(description: "No test spreadsheet command") }
        }
    }
}
