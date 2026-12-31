import XCTest

final class OrbitTouchProbe: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RENDERER"] = "component"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    @MainActor
    private func searchField(_ app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.firstMatch
        if !field.exists || !field.isHittable {
            let search = app.buttons["Search"].firstMatch
            if search.exists && search.isHittable { search.tap() }
            else { app.swipeDown() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        return field
    }

    @MainActor
    func testProjectSearchOnlyFindsInstalledCopies() {
        let app = launch()
        let examples = app.buttons["open-examples"].firstMatch
        XCTAssertTrue(examples.waitForExistence(timeout: 15))
        let field = searchField(app)
        field.typeText("Previous")
        // The fresh simulator has both built-ins and no previous versions.
        let empty = NSPredicate(format: "label CONTAINS 'No Results'")
        XCTAssertTrue(app.descendants(matching: .any).matching(empty).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(examples.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Previous".count) + " Examples ")
        XCTAssertTrue(examples.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["open-orbit"].firstMatch.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: " Examples ".count) + " sTUdiO ")
        let studio = app.descendants(matching: .any)["open-studio"].firstMatch
        XCTAssertTrue(studio.waitForExistence(timeout: 5))
        XCTAssertTrue(studio.isHittable)
        XCTAssertFalse(examples.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(empty).firstMatch.exists)
    }

    @MainActor
    func testBackAndReopenCurrentSource() throws {
        let app = launch()
        let orbit = app.buttons["open-orbit"].firstMatch
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        orbit.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let source = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(source.contains("gravityV1"))

        func backToFiles() {
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "Back left the file selected")
        }
        backToFiles()
        searchField(app).typeText("Gravity.swift")
        let file = app.descendants(matching: .any)["Orbit/Abilities/Gravity.swift"].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "Could not reopen the same file")
        XCTAssertEqual(editor.value as? String, source)
        backToFiles()
        app.buttons["Projects"].firstMatch.tap()
        XCTAssertTrue(orbit.waitForExistence(timeout: 5))
    }

    @MainActor
    func testShareReviewMatchesFirstChoiceAndSwitchesInBothDirections() throws {
        for firstRemix in [true, false] {
            let app = launch()
            defer { app.terminate() }
            let orbit = app.buttons["open-orbit"].firstMatch
            XCTAssertTrue(orbit.waitForExistence(timeout: 15))
            orbit.tap()
            let editor = app.textViews.firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 15))
            let source = try XCTUnwrap(editor.value as? String)
            XCTAssertTrue(source.contains("func gravityV1("))

            // A single-file review and a game remix both offer Create Link.
            // Check the actual payload description before asking for a link.
            for remix in [firstRemix, !firstRemix, firstRemix] {
                let share = app.buttons["Share Orbit or Swift Source"].firstMatch
                XCTAssertTrue(share.waitForExistence(timeout: 5))
                share.tap()
                let choice = remix ? "Share Orbit Remix" : "Share Swift Source"
                let button = app.buttons.matching(NSPredicate(format: "label == %@", choice)).firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 5))
                button.tap()
                let close = app.buttons["Close"].firstMatch
                XCTAssertTrue(close.waitForExistence(timeout: 10))
                let bytes = "Gravity.swift · \(source.utf8.count) bytes · "
                let all = app.descendants(matching: .any)
                let summary = all.matching(NSPredicate(format: "label CONTAINS %@", bytes)).firstMatch
                XCTAssertTrue(summary.waitForExistence(timeout: 15))
                XCTAssertTrue(summary.label.contains(remix ? "link characters" : "No assets, chat or other files"),
                              "Wrong review for \(choice)")
                let defaults = all.matching(NSPredicate(format: "label == 'Game defaults'")).firstMatch
                XCTAssertEqual(defaults.exists, remix)

                // A short screen can place the action below the source.
                let create = app.buttons["create-source-link"].firstMatch
                for _ in 0..<4 {
                    if create.exists && create.isHittable { break }
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.79))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
                    start.press(forDuration: 0.06, thenDragTo: end)
                }
                XCTAssertTrue(create.isHittable)
                create.tap()
                let copy = app.buttons["copy-source-link"].firstMatch
                XCTAssertTrue(copy.waitForExistence(timeout: 15))
                XCTAssertTrue(copy.isEnabled)
                // The link stays local. Never copy, share or open it.
                close.tap()
                XCTAssertTrue(close.waitForNonExistence(timeout: 6))
                XCTAssertTrue(editor.waitForExistence(timeout: 8))
                XCTAssertEqual(editor.value as? String, source)
            }
        }
    }

    @MainActor
    func testOrbitRunUsesTouchControls() {
        let app = launch()

        func visible(_ item: XCUIElement, _ name: String) {
            XCTAssertTrue(item.waitForExistence(timeout: 15), "Missing \(name)")
            XCTAssertTrue(item.isHittable, "\(name) is out of reach")
        }
        func capture(_ name: String) {
            let photo = XCTAttachment(screenshot: app.screenshot())
            photo.name = name
            photo.lifetime = .keepAlways
            add(photo)
        }
        func flight(tool: String) {
            // The stick and gravity pad use drag gestures.
            let controls = app.descendants(matching: .any)
            visible(controls["Move"].firstMatch, "Move stick")
            visible(app.buttons["Jump"].firstMatch, "Jump")
            visible(controls[tool].firstMatch, tool)
            visible(app.buttons["Switch"].firstMatch, "Switch")
            for hint in ["WASD", "Space to jump", "use the keyboard", "right click"] {
                let keyboard = NSPredicate(format: "label CONTAINS[c] %@", hint)
                XCTAssertFalse(app.staticTexts.matching(keyboard).firstMatch.exists, "Desktop hint “\(hint)” on iPhone")
            }
        }

        let orbit = app.buttons["open-orbit"].firstMatch
        visible(orbit, "Orbit project")
        orbit.tap()
        let run = app.buttons["run-product"].firstMatch
        visible(run, "Run in the package editor")
        run.tap()
        let close = app.buttons["stop-running-app"].firstMatch
        visible(close, "Close running project")
        // SwiftUI can include the decorative arrow in this button's label.
        let begin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Begin flight'")).firstMatch
        visible(begin, "Begin flight")
        capture("Orbit title")
        begin.tap()
        visible(app.buttons["Jump"].firstMatch, "Jump after Begin flight")
        capture("Flight controls")
        flight(tool: "Attract")
        app.buttons["Switch"].firstMatch.tap()
        visible(app.descendants(matching: .any)["Repel"].firstMatch, "Repel after switching tools")

        let inspector = app.buttons["show-inspector"].firstMatch
        visible(inspector, "Show Inspector")
        inspector.tap()
        let gravity = app.sliders["Gravity"].firstMatch
        XCTAssertTrue(gravity.waitForExistence(timeout: 10), "Missing Orbit inspector")
        capture("Orbit inspector")
        // Dismiss the compact inspector sheet, leaving the Run sheet open.
        let handle = app.descendants(matching: .any)["Grabber"].firstMatch
        let anchor = handle.exists && handle.isHittable ? handle : app.buttons["Pause"].firstMatch
        let start = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(gravity.waitForNonExistence(timeout: 8), "Inspector did not dismiss")
        flight(tool: "Repel")
        capture("Returned to the same flight")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8), "Close left the player open")
        visible(run, "Run in the restored editor")
    }
}
