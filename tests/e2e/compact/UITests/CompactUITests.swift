import XCTest
import UIKit

final class CompactUITests: XCTestCase {
    // Xcode runs this suite serially. continueAfterFailure stops the
    // current method, but otherwise launches the entire next application.
    @MainActor private static var contentIncomplete = false

    @MainActor
    func testContentAndSource() async throws {
        Self.contentIncomplete = true
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let shaker = XCUIApplication(bundleIdentifier: "com.LoganShire.Shaker")
        shaker.launchEnvironment["TZ"] = "UTC"
        shaker.launchEnvironment["ISO_SHAKER_CANNED_NETWORK"] = "1"
        shaker.launch()

        func capture(_ name: String, from screen: XCUIScreenshot? = nil) {
            let capture = XCTAttachment(screenshot: screen ?? XCUIScreen.main.screenshot())
            capture.name = name
            capture.lifetime = .keepAlways
            add(capture)
            let tree = XCTAttachment(string: shaker.debugDescription)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        func visible(_ item: XCUIElement, _ name: String, seconds: TimeInterval = 18) throws {
            guard item.exists || item.waitForExistence(timeout: seconds),
                  item.isHittable || item.wait(for: \.isHittable, toEqual: true, timeout: 8) else {
                capture(name + "-unavailable")
                throw NSError(domain: "CompactUI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot reach \(name)."])
            }
        }
        func tap(_ identifier: String) throws {
            let button = shaker.buttons[identifier].firstMatch
            try visible(button, identifier)
            button.tap()
        }
        func check(_ element: XCUIElement, _ name: String, value: String, contains: Bool = false) throws {
            try visible(element, name)
            let predicate = NSPredicate(format: contains ? "value CONTAINS %@" : "value == %@", value)
            if predicate.evaluate(with: element) { return }
            let match = XCTNSPredicateExpectation(predicate: predicate, object: element)
            guard XCTWaiter.wait(for: [match], timeout: 10) == .completed else {
                capture(name + "-unexpected")
                throw NSError(domain: "CompactUI", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Expected \(name) to show \(value)."
                ])
            }
        }
        let height = shaker.buttons["studio-value-height"].firstMatch
        let slider = shaker.sliders["studio-field-height"].firstMatch
        let tool = shaker.buttons["studio-tool"].firstMatch
        let wire = shaker.buttons["studio-wire"].firstMatch
        func checkHeight(_ expected: String) throws {
            try check(height, "Height", value: expected)
            try visible(slider, "Height slider")
            XCTAssertEqual(slider.label, "Height")
            XCTAssertEqual(height.label, "Edit Height")
        }
        func source(height: String, shot: String) throws -> String {
            try tap("Show Source")
            let editor = shaker.textViews["editor"].firstMatch
            try check(editor, "Swift source", value: "Vase(height: \(height),", contains: true)
            try visible(shaker.buttons["run-product"].firstMatch, "Run product")
            capture(shot)
            XCTAssertFalse(shaker.buttons["Save"].exists)
            XCTAssertFalse(shaker.buttons["Edit source"].exists)
            return try XCTUnwrap(editor.value as? String)
        }
        func openStudio(height: String) throws {
            try tap("open-with")
            let option = shaker.buttons.matching(NSPredicate(
                format: "label == '3D Studio' OR label == 'Falling Vase · 3D Studio'"
            )).firstMatch
            try visible(option, "3D Studio")
            option.tap()
            try checkHeight(height)
        }

        let examples = shaker.buttons["Examples"].firstMatch
        try visible(examples, "Examples", seconds: 70)
        capture("01-projects")
        examples.tap()
        let vase = shaker.buttons.matching(NSPredicate(
            format: "(identifier BEGINSWITH 'content-' OR identifier BEGINSWITH 'open-document-') AND label CONTAINS 'Falling Vase'"
        )).firstMatch
        // On a busy simulator the input event can outlast a long press.
        // Recover only from the project context menu, once. Never press
        // its destructive command or turn a missing project into a pass.
        let remove = shaker.buttons["Remove from Sidebar"].firstMatch
        if !vase.exists, remove.exists, remove.isHittable {
            let outside = shaker.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.72))
            guard !remove.frame.insetBy(dx: -22, dy: -22).contains(outside.screenPoint) else {
                capture("project-menu-blocked")
                throw NSError(domain: "CompactUI", code: 3)
            }
            print("Dismissing the unexpected Examples context menu and retrying the tap once.")
            outside.tap()
            guard remove.wait(for: \.exists, toEqual: false, timeout: 8) else {
                capture("project-menu-still-open")
                throw NSError(domain: "CompactUI", code: 4)
            }
            try visible(examples, "Examples")
            examples.tap()
        }
        try visible(vase, "Falling Vase", seconds: 45)
        let room = shaker.buttons.matching(NSPredicate(
            format: "(identifier BEGINSWITH 'content-' OR identifier BEGINSWITH 'open-document-') AND label CONTAINS 'Living Room'"
        )).firstMatch
        try visible(room, "Living Room", seconds: 60)
        try visible(shaker.buttons["package-product"].firstMatch, "Current product", seconds: 60)
        // Labels arrive before the two scene renders. Check the pixels
        // we actually attach, without publishing test state from the app.
        let deadline = ContinuousClock.now + .seconds(60)
        while true {
            let screen = XCUIScreen.main.screenshot()
            if Self.renderedPreview(vase.frame, in: screen.image),
               Self.renderedPreview(room.frame, in: screen.image) {
                capture("02-content", from: screen)
                break
            }
            guard ContinuousClock.now < deadline else {
                capture("02-missing-previews", from: screen)
                throw NSError(domain: "CompactUI", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Falling Vase and Living Room did not both render."
                ])
            }
            try await Task.sleep(for: .seconds(1))
        }
        vase.tap()

        try visible(tool, "Tool", seconds: 40)
        XCTAssertEqual(tool.label, "Tool")
        try check(tool, "Tool", value: "Orbit")
        try check(wire, "Wireframe", value: "Off")
        try check(shaker.buttons["studio-object"].firstMatch, "Selected object", value: "Vase")
        try checkHeight("0.43")
        for id in ["studio-tool", "studio-camera", "studio-zoom-out", "studio-zoom-in", "studio-wire",
                   "studio-object", "studio-value-height"] {
            let control = shaker.buttons[id].firstMatch
            try visible(control, id)
            // Allow a half point for rounding to physical display pixels.
            let frame = control.frame
            XCTAssertGreaterThanOrEqual(frame.width, 43.5, id)
            XCTAssertGreaterThanOrEqual(frame.height, 43.5, id)
        }
        let viewport = shaker.staticTexts["Vase  ·  Orbit"].firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 15))
        XCTAssertLessThan(viewport.frame.midY, height.frame.minY)
        capture("03-studio")
        let original = try source(height: "0.43", shot: "04-source")
        try openStudio(height: "0.43")

        for (choice, expected) in [("Pan", "Pan"), ("Move", "Move X"), ("Y", "Move Y"), ("Orbit", "Orbit")] {
            try tap("studio-tool")
            try tap(choice)
            try check(tool, "Tool", value: expected)
        }
        try tap("studio-zoom-in")
        try tap("studio-camera")
        try tap("Frame All")
        try tap("studio-wire")
        try check(wire, "Wireframe", value: "On")
        capture("05-wireframe")
        try tap("studio-wire")
        try check(wire, "Wireframe", value: "Off")
        try tap("studio-camera")
        try tap("Home")

        XCUIDevice.shared.orientation = .landscapeLeft
        try checkHeight("0.43")
        XCTAssertGreaterThan(shaker.frame.width, shaker.frame.height)
        XCTAssertTrue(viewport.waitForExistence(timeout: 15))
        XCTAssertLessThan(viewport.frame.midX, slider.frame.minX)
        capture("06-landscape")
        XCUIDevice.shared.orientation = .portrait
        try checkHeight("0.43")
        XCTAssertLessThan(shaker.frame.width, shaker.frame.height)

        let entry = shaker.textFields["studio-entry-height"].firstMatch
        try tap("studio-value-height")
        try check(entry, "Height entry", value: "0.43")
        try tap("Cancel")
        try checkHeight("0.43")
        try tap("studio-value-height")
        try check(entry, "Height entry", value: "0.43")
        // Tap the empty trailing end to place the insertion point after the
        // number. Submit on Return even if the keyboard covers Apply.
        entry.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        entry.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "63\n")
        try checkHeight("0.63")
        capture("07-edited")
        let changed = try source(height: "0.63", shot: "08-edited-source")
        XCTAssertEqual(changed, original.replacingOccurrences(of: "Vase(height: 0.43,", with: "Vase(height: 0.63,"))

        // Switching to Swift and back must preserve the same undo history.
        try openStudio(height: "0.63")
        try tap("Undo")
        try checkHeight("0.43")
        try tap("Redo")
        try checkHeight("0.63")
        try tap("Undo")
        try checkHeight("0.43")
        capture("09-restored")
        let restored = try source(height: "0.43", shot: "10-restored-source")
        XCTAssertEqual(restored, original)

        // Launch two different executable products while keeping the same
        // visual editor file selected. Match content unique to each guest.
        for (product, text, name) in [("2048", "Swipe the board to merge tiles.", "17-game"),
                                      ("Pokedex", "Bulbasaur", "18-index")] {
            try tap("package-product")
            try tap(product)
            try tap("run-product")
            let sheet = shaker.buttons["stop-running-app"].firstMatch
            try visible(sheet, product + "-launch", seconds: 120)
            let mark = shaker.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", text)
            ).firstMatch
            try visible(mark, product + "-content", seconds: 45)
            capture(name)
            sheet.tap()
            try visible(shaker.buttons["run-product"].firstMatch, "Return from " + product)
            try check(shaker.textViews["editor"].firstMatch, "Source after " + product, value: original)
        }
        Self.contentIncomplete = false
    }
}

extension CompactUITests {
    /// Start with the user's New Project flow, so this also exercises app-local
    /// Files storage and switching products without a template-specific hook.
    @MainActor
    func testThreeProducts() throws {
        if Self.contentIncomplete { throw XCTSkip("Preserve the failed content proof and stop here.") }
        Self.contentIncomplete = true
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.LoganShire.Shaker")
        app.launchEnvironment["TZ"] = "UTC"
        app.launch()

        func save(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }

        func waitFor(_ element: XCUIElement, _ name: String, seconds: TimeInterval = 18) throws {
            guard element.exists || element.waitForExistence(timeout: seconds) else {
                save(name + "-missing")
                throw NSError(domain: "ShakerProducts", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Missing " + name
                ])
            }
        }

        func press(_ identifier: String, seconds: TimeInterval = 18) throws {
            let button = app.buttons[identifier].firstMatch
            try waitFor(button, identifier, seconds: seconds)
            guard button.isHittable || button.wait(for: \.isHittable, toEqual: true, timeout: 8),
                  button.isEnabled else {
                save(identifier + "-blocked")
                throw NSError(domain: "ShakerProducts", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Disabled " + identifier
                ])
            }
            button.tap()
        }

        func product(_ name: String, action: String) throws {
            try press("package-product")
            try press(name)
            let run = app.buttons["run-product"].firstMatch
            try waitFor(run, name)
            XCTAssertEqual(run.label, action)
            try press("run-product")
        }

        try press("project-menu", seconds: 65)
        try press("new-project")
        let template = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@", "App, Library and Command Line Tool"
        )).firstMatch
        try waitFor(template, "Select Toolkit")
        template.tap()
        save("11-new-kit")
        try press("create-package")
        try waitFor(app.buttons["package-product"].firstMatch, "My App", seconds: 40)
        save("12-open-kit")

        try product("ProjectLibrary", action: "Build")
        try waitFor(app.alerts["Build Succeeded"].firstMatch, "Build library", seconds: 120)
        XCTAssertFalse(app.buttons["stop-running-app"].exists)
        save("13-build-library")
        try press("OK")

        try product("MyCLI", action: "Run")
        let input = app.textFields["command-input"].firstMatch
        try waitFor(input, "Terminal", seconds: 120)
        XCTAssertTrue(input.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        input.tap()
        input.typeText("Ada")
        try press("command-send")
        let expected = app.staticTexts.matching(NSPredicate(
            format: "identifier == 'command-output' AND label CONTAINS 'Hello, Ada!'"
        )).firstMatch
        try waitFor(expected, "Read CLI response")
        let status = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS 'Exited with status 0'"
        )).firstMatch
        try waitFor(status, "CLI exit")
        save("14-terminal")
        try press("stop-running-app")

        try product("MyApp", action: "Run")
        try waitFor(app.buttons["stop-running-app"].firstMatch, "App sheet", seconds: 120)
        try waitFor(app.staticTexts["Hello"].firstMatch, "App resource greeting", seconds: 45)
        save("15-application")
        try press("show-inspector")
        let hierarchy = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'run-hierarchy' AND (label CONTAINS 'Hello' OR value CONTAINS 'Hello')"
        )).firstMatch
        try waitFor(hierarchy, "Rendered guest hierarchy")
        save("16-inspector")
        // The compact inspector starts at the medium detent. Its Form
        // doesn't create accessibility nodes for offscreen file rows.
        let library = app.staticTexts["Sources/ProjectLibrary/Greeting.swift"].firstMatch
        let resource = app.staticTexts["Resources/ProjectLibrary/Message.txt"].firstMatch
        for _ in 0..<3 {
            if library.exists && resource.exists { break }
            let form = app.collectionViews.firstMatch
            if form.exists && form.isHittable { form.swipeUp() }
            else { app.staticTexts["View hierarchy"].firstMatch.swipeUp() }
        }
        try waitFor(library, "Library input")
        try waitFor(resource, "Bundled resource")
        save("19-inputs")
        Self.contentIncomplete = false
    }
}

extension CompactUITests {
    // In both of these scenes the preview fills the card with color. A
    // placeholder is neutral except for the small cube in its center.
    @MainActor private static func renderedPreview(_ card: CGRect, in screen: UIImage) -> Bool {
        let region = CGRect(x: card.minX + card.width * 0.1, y: card.minY + card.width * 0.08,
                            width: card.width * 0.8, height: card.width * 0.46)
        let pixels = region.applying(CGAffineTransform(scaleX: screen.scale, y: screen.scale))
        guard let image = screen.cgImage?.cropping(to: pixels.integral),
              let context = CGContext(data: nil, width: 32, height: 20, bitsPerComponent: 8,
                                      bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                        | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 20))
        return withExtendedLifetime(context) {
            let rgb = data.assumingMemoryBound(to: UInt8.self)
            var colorful = 0
            for offset in stride(from: 0, to: 32 * 20 * 4, by: 4) {
                let (r, g, b) = (rgb[offset], rgb[offset + 1], rgb[offset + 2])
                if max(r, g, b) - min(r, g, b) >= 12 { colorful += 1 }
            }
            return colorful >= 32 * 20 / 4
        }
    }

    /// Exercise the installed app's Creative Album. Both inputs are generated
    /// locally by New Project. Neither preview needs a picker or a microphone.
    @MainActor
    func testVisualTools() throws {
        if Self.contentIncomplete { throw XCTSkip("Preserve the failed project proof and stop here.") }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.LoganShire.Shaker")
        app.launchEnvironment["TZ"] = "UTC"
        app.launch()

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }

        func require(_ element: XCUIElement, _ name: String, seconds: TimeInterval = 60) throws {
            guard element.waitForExistence(timeout: seconds) else {
                capture("missing-" + name)
                throw NSError(domain: "ShakerTools", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Missing " + name
                ])
            }
        }

        func tap(_ element: XCUIElement, _ name: String, scroll: Bool = false, seconds: TimeInterval = 60) throws {
            // A compact Form may lazily create rows only after a scroll.
            if scroll && !element.waitForExistence(timeout: 4) { app.swipeUp() }
            try require(element, name, seconds: seconds)
            if scroll && !element.isHittable { app.swipeUp() }
            guard element.wait(for: \.isHittable, toEqual: true, timeout: 30), element.isEnabled else {
                capture("blocked-" + name)
                throw NSError(domain: "ShakerTools", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Cannot tap " + name
                ])
            }
            element.tap()
        }

        func button(_ id: String) -> XCUIElement { app.buttons[id].firstMatch }
        // These sheets contain sliders and a waveform that takes drags
        // immediately. Start in the trailing padding to scroll the sheet.
        func scrollSheet(up: Bool) {
            let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.4))
            let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.77))
            (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low)
        }
        func open(_ name: String) throws {
            let item = app.buttons.matching(NSPredicate(
                format: "(identifier BEGINSWITH 'content-' OR identifier BEGINSWITH 'open-document-') AND label CONTAINS %@",
                name
            )).firstMatch
            try tap(item, name, scroll: true)
        }

        try tap(button("project-menu"), "Projects", seconds: 65)
        try tap(button("new-project"), "New Project")
        let template = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Creative Album")
        ).firstMatch
        try tap(template, "Creative Album", scroll: true)
        // The toolkit test uses the default name in the same simulator.
        let name = app.textFields["create-package-name"].firstMatch
        try require(name, "Album name")
        let original = try XCTUnwrap(name.value as? String)
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: original.count) + "Studio.shaker")
        XCTAssertEqual(name.value as? String, "Studio.shaker")
        try tap(button("create-package"), "Create Album")

        try open("Daybreak")
        try require(button("Export BMP…"), "Rendered Daybreak")
        try tap(button("image-live-trace"), "Live Trace", scroll: true)
        let paths = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'path' AND label CONTAINS 'commands'"
        )).firstMatch
        if !paths.waitForExistence(timeout: 8) { scrollSheet(up: true) }
        try require(paths, "Traced paths")
        if !paths.isHittable { scrollSheet(up: true) }
        XCTAssertTrue(paths.wait(for: \.isHittable, toEqual: true, timeout: 30))
        capture("20-live-trace")
        if !button("Cancel").isHittable { scrollSheet(up: false) }
        try tap(button("Cancel"), "Cancel trace")
        try require(button("image-live-trace"), "Return to Daybreak")
        try tap(button("Close"), "Close Daybreak")

        try open("Chime")
        try require(button("audio-play-keyboard"), "Rendered Chime")
        // The individual controls must be discoverable even on a host
        // without audio output. A container ID can hide all its child IDs.
        let play = button("audition-play")
        try require(play, "Play Chime")
        let position = app.staticTexts["audition-position"].firstMatch
        try require(position, "Chime playhead")
        #if !SHAKER_NO_AUDIO_HARDWARE
        // Use the installed player's very first Play, before any other audio
        // has primed the route. A changed button label alone isn't playback.
        XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        let movement = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", position.label), object: position
        )
        try tap(play, "First Play", scroll: true)
        XCTAssertEqual(XCTWaiter.wait(for: [movement], timeout: 30), .completed)
        XCTAssertFalse(app.staticTexts["audition-error"].firstMatch.exists)
        #endif

        try tap(button("audio-play-keyboard"), "Open Chime keyboard", scroll: true)
        let record = button("take-record")
        try require(record, "Record control")
        let firstKey = button("piano-key-KeyA")
        try require(firstKey, "First white key")
        #if SHAKER_NO_AUDIO_HARDWARE
        // The host checked both Core Audio answers before building this test.
        // Never switch to this branch in response to a failed playback check.
        let issue = app.staticTexts["piano-error"].firstMatch
        try require(issue, "Keyboard output guidance")
        XCTAssertTrue(issue.label.hasPrefix("No audio output is available."), issue.label)
        XCTAssertFalse(record.isEnabled)
        XCTAssertFalse(firstKey.isEnabled)
        #else
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 45))
        try tap(record, "Record first key", scroll: true)
        // Strike the lower part of the key, below the overlapping black keys.
        firstKey.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).press(forDuration: 0.18)
        try tap(record, "Stop recording")
        let count = app.staticTexts["take-time"].firstMatch
        try require(count, "Recorded note count")
        XCTAssertTrue(count.label.hasPrefix("1 note "), count.label)
        XCTAssertTrue(button("take-play").isEnabled)
        XCTAssertFalse(app.staticTexts["piano-error"].firstMatch.exists)
        #endif
        let done = button("audio-keyboard-done")
        if !done.isHittable { scrollSheet(up: false) }
        try tap(done, "Close Chime keyboard")
        try tap(button("audio-analyze-input"), "Analyze Current Input", scroll: true)
        let match = app.staticTexts["audio-waveform-match"].firstMatch
        if !match.waitForExistence(timeout: 8) { scrollSheet(up: true) }
        try require(match, "Waveform comparison")
        XCTAssertTrue(match.label.contains("%"), match.label)
        if !match.isHittable { scrollSheet(up: true) }
        XCTAssertTrue(match.wait(for: \.isHittable, toEqual: true, timeout: 30))
        capture("21-reconstruction")
        let cancel = button("audio-cancel-analysis")
        if !cancel.isHittable { scrollSheet(up: false) }
        try tap(cancel, "Cancel reconstruction")
        try require(button("audio-play-keyboard"), "Return to Chime")
        try tap(button("Close"), "Close Chime")
    }
}
