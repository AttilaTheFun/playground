// The Playground on a real iPhone (tests/ios_device/project.yml): the
// installed app's shell and two templates under each renderer, and the live
// site in Mobile Safari, each pictured with XCUIScreen into the run's
// .xcresult. Nimbus runs them on its lab iPhone; pick some with
// --only-testing (PlaygroundDeviceTests/PlaygroundAppTests/testLivingTypographyMetalProject).
//
// The app's launch environment does the navigating, so a test needs no taps
// to reach what it pictures:
// - ISO_PLAYGROUND_RENDERER: the shell's renderer (component or metal);
// - ISO_PLAYGROUND_PROJECT_RENDERER: a run's (component or metal);
// - ISO_PLAYGROUND_TEMPLATE: the project to open, made from that template
//   when the install has none (one installed before it shipped);
// - ISO_PLAYGROUND_RUN_PROJECT: build and run that project at launch.
//
// A run builds on the phone first (the app's compiler), so its waits are
// long. Under MetalRenderer a run's text may reach no accessibility element,
// so a run waits for its first words, then pictures what is there either
// way: the picture is the result. Only the SwiftUI runs, whose text is
// always an element, fail when it never comes.

import XCTest

/// A picture of the whole screen, kept in the run's results.
@MainActor
private func picture(_ name: String, in test: XCTestCase) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    test.add(attachment)
}

/// Whether any element's label or value contains `text` within `timeout`.
@MainActor
private func shows(_ text: String, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
    // Labels only: an element's value can be a number, which CONTAINS can't take.
    let predicate = NSPredicate(format: "label CONTAINS %@", text)
    return app.descendants(matching: .any).matching(predicate).firstMatch.waitForExistence(timeout: timeout)
}

@MainActor
final class PlaygroundAppTests: XCTestCase {
    static let bundleID = "com.LoganShire.Playground"
    /// A run's first words, by template.
    static let firstWords = ["Living Typography": "Drag the glass orb", "Floating Menu": "picked="]

    private func launch(shell: String, project: String? = nil, run template: String? = nil) -> XCUIApplication {
        continueAfterFailure = true
        let app = XCUIApplication(bundleIdentifier: Self.bundleID)
        app.terminate()
        app.launchEnvironment["ISO_PLAYGROUND_RENDERER"] = shell
        if let project { app.launchEnvironment["ISO_PLAYGROUND_PROJECT_RENDERER"] = project }
        if let template {
            app.launchEnvironment["ISO_PLAYGROUND_TEMPLATE"] = template
            app.launchEnvironment["ISO_PLAYGROUND_RUN_PROJECT"] = template
        }
        app.launch()
        return app
    }

    /// The shell alone: its project list, under `shell`.
    private func shell(_ shell: String) {
        let app = launch(shell: shell)
        let listed = shows("Counter", in: app, timeout: 60)
        sleep(2)
        picture("shell-\(shell)-projects\(listed ? "" : "-no-list")", in: self)
        XCTAssertTrue(app.state == .runningForeground, "the Playground isn't running under the \(shell) shell")
    }

    /// `template` built and run, under the `shell` and `project` renderers.
    private func run(_ template: String, shell: String, project: String) {
        let app = launch(shell: shell, project: project, run: template)
        let name = "\(template.replacingOccurrences(of: " ", with: "-"))-shell-\(shell)-project-\(project)"
        let words = Self.firstWords[template] ?? template
        let shown = shows(words, in: app, timeout: 300)
        sleep(3)
        picture(name + (shown ? "" : "-no-text"), in: self)
        XCTAssertTrue(app.state == .runningForeground, "\(name): the Playground ended")
        if project == "component" {
            XCTAssertTrue(shown, "\(name): \"\(words)\" never showed")
        }
    }

    func testShellSwiftUI() { shell("component") }
    func testShellMetal() { shell("metal") }

    func testLivingTypographySwiftUIProject() { run("Living Typography", shell: "component", project: "component") }
    func testLivingTypographyMetalProject() { run("Living Typography", shell: "component", project: "metal") }
    func testLivingTypographyMetalShell() { run("Living Typography", shell: "metal", project: "component") }
    func testLivingTypographyMetalShellMetalProject() { run("Living Typography", shell: "metal", project: "metal") }

    func testFloatingMenuSwiftUIProject() { run("Floating Menu", shell: "component", project: "component") }
    func testFloatingMenuMetalProject() { run("Floating Menu", shell: "component", project: "metal") }
    func testFloatingMenuMetalShell() { run("Floating Menu", shell: "metal", project: "component") }
    func testFloatingMenuMetalShellMetalProject() { run("Floating Menu", shell: "metal", project: "metal") }
}

/// The live site in Mobile Safari: a template run on the page's default
/// project renderer (the DOM) and with ?projectRenderer=webGPU (the DOM
/// again where Safari has no WebGPU, as the page says in its log).
@MainActor
final class PlaygroundSafariTests: XCTestCase {
    static let site = "https://attilathefun.github.io/playground/playground/"

    private func open(_ template: String, webGPU: Bool) {
        continueAfterFailure = true
        var parts = URLComponents(string: Self.site)!
        parts.queryItems = [URLQueryItem(name: "ISO_PLAYGROUND_RUN_PROJECT", value: template)]
        if webGPU { parts.queryItems?.append(URLQueryItem(name: "projectRenderer", value: "webGPU")) }
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        safari.open(parts.url!)
        let words = PlaygroundAppTests.firstWords[template] ?? template
        // The page loads its wasm, compiles the project in the browser, then runs it.
        let shown = shows(words, in: safari, timeout: 300)
        sleep(3)
        let name = "safari-\(template.replacingOccurrences(of: " ", with: "-"))-\(webGPU ? "webgpu" : "default")"
        picture(name + (shown ? "" : "-no-text"), in: self)
        XCTAssertTrue(shown, "\(name): \"\(words)\" never showed")
    }

    func testLivingTypographyDefault() { open("Living Typography", webGPU: false) }
    func testLivingTypographyWebGPU() { open("Living Typography", webGPU: true) }
    func testFloatingMenuDefault() { open("Floating Menu", webGPU: false) }
    func testFloatingMenuWebGPU() { open("Floating Menu", webGPU: true) }
}
