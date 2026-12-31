import XCTest

final class OrbitTouchProbe: XCTestCase {
    @MainActor
    func testOrbitRunUsesTouchControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RENDERER"] = "component"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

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
