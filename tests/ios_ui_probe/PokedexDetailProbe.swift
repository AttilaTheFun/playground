import XCTest

final class PokedexDetailProbe: XCTestCase {
    @MainActor
    private func assertSourceEditor(_ app: XCUIApplication) {
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["run-product"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["toggle-preview"].exists)
        XCTAssertFalse(app.buttons["Edit source"].exists)
        XCTAssertFalse(app.buttons["Save"].exists)
        XCTAssertFalse(app.buttons["stop-running-app"].exists)
    }

    @MainActor
    func testDetailArtwork() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "Pokédex"
        app.launch()
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        // Full-screen run builds the project first (embedded compiler), then
        // the list loads through the injected NetworkService.
        let row = app.staticTexts["Bulbasaur"].firstMatch
        if !row.waitForExistence(timeout: 180) {
                try? app.debugDescription.write(toFile: outDir + "/no_list.txt", atomically: true, encoding: .utf8)
            XCTFail("list never loaded")
            return
        }
        func pushed() -> Bool { app.staticTexts["Grass"].firstMatch.waitForExistence(timeout: 12) }
        var how = "none"
        row.tap()
        if pushed() { how = "element tap" } else {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if pushed() { how = "coordinate tap" } else {
                row.press(forDuration: 0.15)
                if pushed() { how = "press" } else {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.2)).tap()
                    if pushed() { how = "chevron tap" }
                }
            }
        }
        sleep(12)
        try? ("pushed via: " + how + "\n" + app.debugDescription).write(toFile: outDir + "/detail_tree.txt", atomically: true, encoding: .utf8)
    }

    /// Open a saved source, run it, visit the editor and try the web run.
    @MainActor
    func testProjectFlow() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_OPEN_PROJECT"] = "Pokédex"
        app.launch()
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        func dump(_ name: String) {
            try? app.debugDescription.write(toFile: outDir + "/\(name).txt", atomically: true, encoding: .utf8)
        }
        assertSourceEditor(app)
        let play = app.buttons["run-product"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30), "no play button")
        play.tap()
        _ = app.staticTexts["Building…"].firstMatch.waitForExistence(timeout: 5)
        let row = app.staticTexts["Bulbasaur"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 180), "native run never showed the list")
        XCTAssertTrue(app.buttons["show-inspector"].exists)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Grass"].firstMatch.waitForExistence(timeout: 15), "detail never pushed")
        sleep(3)
        dump("flow_native_detail")
        let back = app.navigationBars["Bulbasaur"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 3), "pushed screen has no back button")
        back.tap(); sleep(2); dump("flow_after_back")
        XCTAssertTrue(app.staticTexts["Ivysaur"].firstMatch.waitForExistence(timeout: 5), "back did not pop to the list")
        app.buttons["stop-running-app"].firstMatch.tap()
        assertSourceEditor(app)
        dump("flow_editor")
        play.press(forDuration: 1)
        let web = app.buttons["run-web"].firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 5))
        web.tap()
        XCTAssertTrue(app.staticTexts["Bulbasaur"].firstMatch.waitForExistence(timeout: 120), "web run never showed the list")
        sleep(3)
        dump("flow_web")
    }

    /// The compact sheet opens on the panes list. There is no phone listener.
    @MainActor
    func testSettingsNavigation() throws {
        let app = XCUIApplication()
        app.launch()
        let settings = app.buttons["settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let setup = app.descendants(matching: .any)["settings-mcp"].firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        setup.tap()
        let explanation = app.staticTexts.containing(NSPredicate(
            format: "label CONTAINS 'Open Shaker on Mac or Linux'")).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["mcp-enable"].exists)
        XCTAssertFalse(app.buttons["Sign in with OpenRouter"].exists)
    }

    /// Interrupt a full-screen run, then reopen its source without launching it.
    @MainActor
    func testReopenSourceAfterInterruptedRun() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "Pokédex"
        app.launch()
        XCTAssertTrue(app.staticTexts["Bulbasaur"].firstMatch.waitForExistence(timeout: 180))
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "ISO_SHAKER_RUN_PROJECT")
        app.launchEnvironment["ISO_SHAKER_OPEN_PROJECT"] = "Pokédex"
        app.launch()
        assertSourceEditor(app)
        XCTAssertTrue((app.textViews.firstMatch.value as? String)?.contains("struct ") == true)
        XCTAssertFalse(app.staticTexts["Bulbasaur"].exists)
    }

    /// Keyboard avoidance in a full-screen run: the Counter project's source
    /// is replaced (from the shell, before launch) with the Snapchat mock,
    /// whose chat screen has a text field at the bottom. Focusing it must
    /// lift the input bar above the keyboard; the screenshot is written for
    /// inspection.
    @MainActor
    func testKeyboardAvoidance() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "Counter"
        app.launch()
        XCTAssertTrue(app.staticTexts["Snapchat"].firstMatch.waitForExistence(timeout: 180), "the mock never showed")
        let row = app.staticTexts["Hao 👻"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no Hao row")
        row.tap()
        let field = app.textFields["Send a chat"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "chat screen never showed its field")
        let before = field.frame
        field.tap()
        sleep(3)
        let after = field.frame
        try? FileManager.default.createDirectory(atPath: "/private/tmp/iso_ui_probe", withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/iso_ui_probe/keyboard.png"))
        try? app.debugDescription.write(toFile: "/private/tmp/iso_ui_probe/keyboard.txt", atomically: true, encoding: .utf8)
        XCTAssertTrue(app.keyboards.count > 0, "keyboard did not appear")
        XCTAssertTrue(after.minY < before.minY - 100, "field did not rise above the keyboard (before y=\(before.minY), after y=\(after.minY))")
    }

    /// The published web Shaker in iOS Safari: open it, tap Run on the
    /// selected project (the in-browser compiler), and dump what happened
    /// (the page shows uncaught errors in an overlay).
    @MainActor
    func testSafariWebShaker() throws {
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        let url = ProcessInfo.processInfo.environment["ISO_WEB_SHAKER_URL"] ?? "https://attilathefun.github.io/shaker/app/"
        let bar = safari.textFields.firstMatch.exists ? safari.textFields.firstMatch : safari.otherElements["Address"].firstMatch
        if !bar.waitForExistence(timeout: 10) { safari.buttons["Address"].firstMatch.tap() }
        let field = safari.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no address field")
        field.tap(); field.typeText(url + "\n")
        // Phone width: the split view shows the sidebar first; open a project.
        let counter = safari.staticTexts["2048"].firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 90), "Shaker did not render (no 2048 row)")
        sleep(2)
        counter.tap()
        let run = safari.buttons["Run project"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 30), "project page did not show Run")
        sleep(2)
        run.tap()
        sleep(90)
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: outDir + "/safari_run.png"))
        try? safari.debugDescription.write(toFile: outDir + "/safari_run.txt", atomically: true, encoding: .utf8)
    }

    /// Run the selected project from its source page and record what rendered.
    @MainActor
    func testPlaySelected() throws {
        let app = XCUIApplication()
        // Keep the shell accessible to XCUITest regardless of its saved
        // choice. ISO_PROBE_RENDERER controls only the selected project.
        app.launchEnvironment["ISO_SHAKER_RENDERER"] = "component"
        if let renderer = ProcessInfo.processInfo.environment["ISO_PROBE_RENDERER"] {
            switch renderer.lowercased() {
            case "gpu", "metal":
                app.launchEnvironment["ISO_SHAKER_PROJECT_RENDERER"] = "metal"
                app.launchEnvironment["ISO_GPU_TREE_DEBUG"] = "1"
            case "swiftui", "component":
                app.launchEnvironment["ISO_SHAKER_PROJECT_RENDERER"] = "component"
            default:
                XCTFail("Unknown ISO_PROBE_RENDERER value: \(renderer)")
                return
            }
        }
        app.launch()
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let play = app.buttons["Run"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30), "no play button")
        play.tap()
        sleep(90)
        try? app.debugDescription.write(toFile: outDir + "/play_selected.txt", atomically: true, encoding: .utf8)
    }

    /// The 2048 sample full screen: swipe the board four ways (frames are
    /// captured from outside with `simctl io screenshot`).
    @MainActor
    func testSwipe2048() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "2048"
        app.launch()
        XCTAssertTrue(app.staticTexts["SCORE"].firstMatch.waitForExistence(timeout: 180), "game never showed")
        sleep(2)
        let board = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
        for (dx, dy) in [(-0.3, 0.0), (0.0, -0.3), (0.3, 0.0), (0.0, 0.3), (-0.3, 0.0), (0.0, -0.3)] {
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dx, dy: 0.38 + dy))
            board.press(forDuration: 0.05, thenDragTo: end)
            usleep(900_000)
        }
        sleep(1)
        // A slow drag held short of release: the moving tiles follow, the
        // blocked ones stretch (screenshot it from outside during the hold).
        let held = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.38))
        board.press(forDuration: 0.1, thenDragTo: held, withVelocity: .slow, thenHoldForDuration: 4)
        sleep(1)
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        try? app.debugDescription.write(toFile: outDir + "/swipe_2048.txt", atomically: true, encoding: .utf8)
    }

    /// The saved Swift opens directly. A fresh project has no chat composer.
    @MainActor
    func testSourcePage() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_OPEN_PROJECT"] = "Counter"
        app.launch()
        assertSourceEditor(app)
        let original = try XCTUnwrap(app.textViews.firstMatch.value as? String)
        XCTAssertTrue(original.contains("@main"))
        XCTAssertFalse(app.buttons["Model"].exists)
        XCTAssertFalse(app.buttons["Attach"].exists)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "ISO_SHAKER_OPEN_PROJECT")
        app.launchEnvironment["ISO_SHAKER_EDIT_PROJECT"] = "Counter"
        app.launch()
        assertSourceEditor(app)
        XCTAssertEqual(app.textViews.firstMatch.value as? String, original)
    }

    /// A saved source requested at startup runs once. A subsequent tap on
    /// the same library entry opens the editor without starting another run.
    @MainActor
    func testReturningToLaunchProjectDoesNotRunItAgain() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "2048"
        app.launch()
        let stop = app.buttons["stop-running-app"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 180))
        stop.tap()
        assertSourceEditor(app)
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let projects = app.buttons["Projects"].firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        projects.tap()
        let row = app.buttons["2048"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        assertSourceEditor(app)
        XCTAssertFalse(stop.waitForExistence(timeout: 3))
    }

    /// Create a Counter from the template picker and open its source.
    @MainActor
    func testNewProjectTemplate() throws {
        let app = XCUIApplication()
        app.launch()
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        func dump(_ name: String) {
            try? app.debugDescription.write(toFile: outDir + "/\(name).txt", atomically: true, encoding: .utf8)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: outDir + "/\(name).png"))
        }
        let plus = app.buttons["new-project"].firstMatch
        if !plus.waitForExistence(timeout: 5) {
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
        }
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "no New Project row in the sidebar")
        plus.tap()
        let counter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Counter'")).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 10), "no template list")
        sleep(1)
        dump("new_project")
        counter.tap()
        app.buttons["Create"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Counter"].firstMatch.waitForExistence(timeout: 10), "the new project did not open")
        sleep(1)
        dump("new_project_created")
    }

    /// Meme Creator: "Choose your own photo…" presents the system photo
    /// picker (the ImagePickerService); picking the first photo swaps the
    /// canvas background.
    @MainActor
    func testMemePicker() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ISO_SHAKER_RUN_PROJECT"] = "Meme Creator"
        app.launch()
        let outDir = "/private/tmp/iso_ui_probe"
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        func dump(_ name: String) {
            try? app.debugDescription.write(toFile: outDir + "/\(name).txt", atomically: true, encoding: .utf8)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: outDir + "/\(name).png"))
        }
        // Plain buttons render as tappable text on this host.
        let choose = app.staticTexts["Choose your own photo…"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 180), "meme creator never showed")
        sleep(3)
        dump("meme_before")
        app.swipeUp()
        sleep(1)
        choose.tap()
        sleep(4)
        dump("meme_picker")
        // The photo picker is a remote view; its photo cells show up as images.
        let photos = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10), "the photo picker did not show photos")
        // The first cell can sit half off-screen; tap the first hittable one.
        if let photo = photos.allElementsBoundByIndex.first(where: { $0.isHittable }) {
            photo.tap()
        } else {
            photos.element(boundBy: 1).tap()
        }
        sleep(5)
        app.swipeDown()
        sleep(2)
        dump("meme_after")
    }
}
