import Foundation

/// An Android target is always the explicit emulator provided by the job.
/// No adb command is sent to a default device. The only application
/// commands below refer to this build of Shaker.
final class AndroidChecks {
    static let board = "Swipe the board to merge tiles."
    static let products = [
        ("2048", board), ("LivingTypography", "Pause"), ("HackerNews", "Hacker News"),
        ("MemeCreator", "Caption"), ("Pokedex", "Pokédex"), ("DatePlanner", "Date Planner"),
        ("MapExplorer", "Places"), ("Slalom", "Drag to steer between the flags."),
    ]
    private static let bundle = ReviewFiles.bundle
    private let command: ([String]) throws -> Data
    private let display: AndroidDisplay
    private let pause: (Double) -> Void
    private(set) var device = ""

    convenience init(adb: String, serial: String, tools: ReviewTools) {
        self.init(command: { args in
            try tools.run("env", [adb, "-s", serial] + args, seconds: args.first == "install" ? 180 : 40)
        })
    }

    init(command: @escaping ([String]) throws -> Data,
         pause: @escaping (Double) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.command = command
        self.pause = pause
        display = AndroidDisplay(package: Self.bundle) { try command(["shell"] + $0) }
    }

    @discardableResult
    private func shell(_ words: String...) throws -> String {
        try String(decoding: command(["shell"] + words), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func verifyDevice() throws {
        device = ""
        let product = try shell("getprop", "ro.product.device")
        let model = try shell("getprop", "ro.product.model")
        let waydroid = product.hasPrefix("waydroid_") && model.lowercased().hasPrefix("waydroid ")
        let emulator = try shell("getprop", "ro.kernel.qemu") == "1" || shell("getprop", "ro.boot.qemu") == "1"
        guard waydroid || emulator else { throw ReviewFailure("Refused a device outside Waydroid or the Android emulator") }
        let release = try shell("getprop", "ro.build.version.release")
        let abi = try shell("getprop", "ro.product.cpu.abi")
        device = "\(model), Android \(release) (\(abi))"
    }

    private func reset() throws {
        try verifyDevice()
        guard try shell("pm", "clear", Self.bundle) == "Success" else {
            throw ReviewFailure("Could not reset Shaker on the disposable instance")
        }
    }

    private func launch() throws {
        try shell("am", "force-stop", Self.bundle)
        try shell("am", "start", "-W", "-n", Self.bundle + "/.MainActivity", "--es", "ISO_SHAKER_CANNED_NETWORK", "1")
        try display.locate("Examples", seconds: 90)
    }

    private func choose(_ product: String) throws {
        try display.tap("Project Options")
        try display.tap("Open Examples")
        try display.choose(product)
    }

    private func checkLog() throws {
        let log = try String(decoding: command(["logcat", "-d"]), as: UTF8.self)
        if let error = log.firstMatch(of: /Fatal signal|FATAL EXCEPTION|Uncaught (Type|Reference|Syntax)?Error|Failed to load module script/) {
            throw ReviewFailure("Android reported \(error.output.0)")
        }
    }

    private func web(_ expected: String) throws {
        _ = try command(["logcat", "-c"])
        try display.tap("Run on the web")
        // The page stays inside Shaker. Check the rendered guest directly.
        do {
            try display.checkWebContent(expected) { try command(["exec-out", "screencap"]) }
        } catch {
            try checkLog()
            throw error
        }
        try checkLog()
    }

    private func runGame() throws {
        _ = try command(["logcat", "-c"])
        try display.tap("Run Product")
        try display.locate(Self.board, seconds: 180, contains: true)
        try checkLog()
    }

    private func toolkit() throws {
        try launch()
        try display.tap("Project Options")
        try display.tap("New Project…")
        let row = try display.locate("App, Library and Command Line Tool", contains: true)
        try shell("input", "tap", String(row.x), String(row.y))
        try display.tap("Create")
        try display.locate("Text(Greeting.message)", contains: true)
        try display.tap("Choose Product")
        try display.tap("ProjectLibrary")
        try display.tap("Build Product")
        try display.locate("Built ProjectLibrary for WASI", seconds: 180)
        try display.choose("MyCLI")
        try display.tap("Run Product")
        try display.locate("Waiting for input", seconds: 180)
        try display.tap("Standard input")
        try shell("input", "text", "Ada")
        try display.tap("Send")
        try display.locate("Hello, Ada!", contains: true)
        try display.locate("Exited with code 0")
        try display.tap("Done")
        try display.choose("MyApp")
        try web("Hello")
    }

    private func openGame() throws {
        try display.tap("Examples")
        try display.locate("Falling Vase", contains: true)
        try display.tap("2048")
        try display.locate("Game2048App", contains: true)
    }

    private func editor() throws -> (AndroidElement, String) {
        guard let frame = AndroidElement.sourceFrame(in: display.current, package: Self.bundle),
              let source = display.nodes.first(where: { $0.title.contains("Game2048App") }),
              try frame.showsSource(command(["exec-out", "screencap"])) else {
            throw ReviewFailure("Expected the 2048 source to be visible in the editor")
        }
        return (source, source.title)
    }

    func editAndReopen(local: Bool = false, review: AndroidEvidence? = nil) throws {
        try launch()
        try openGame()
        let (field, original) = try editor()
        try review?.editCapture("before")
        let marker = "//Shaker" + UUID().uuidString.prefix(8)
        try shell("input", "tap", String(field.center.x), String(field.center.y))
        pause(0.4)
        try shell("input", "keycombination", "KEYCODE_CTRL_LEFT", "KEYCODE_MOVE_END")
        try shell("input", "keyevent", "KEYCODE_ENTER")
        try shell("input", "text", marker)
        try display.locate(marker, contains: true)
        guard let edited = display.nodes.first(where: { $0.title.contains("Game2048App") })?.title,
              edited.hasSuffix(marker),
              edited.dropLast(marker.count).trimmingCharacters(in: .whitespacesAndNewlines) ==
                original.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw ReviewFailure("The editor did not append the expected comment")
        }
        // Run is disabled while autosave is pending.
        try display.locate("Run Product")
        pause(0.6)
        try launch()
        try openGame()
        guard try editor().1.utf8.elementsEqual(edited.utf8) else {
            throw ReviewFailure("The installed package did not preserve the edit across relaunch")
        }
        try review?.editCapture("reopened")
        print("Confirmed the exact edited source after relaunch.")
        if local { try runGame() } else { try web(Self.board) }
    }

    private func snapshots(_ review: AndroidEvidence) throws {
        let automatic = try shell("settings", "get", "system", "accelerometer_rotation")
        let rotation = try shell("settings", "get", "system", "user_rotation")
        defer {
            if let value = Int(rotation) { _ = try? shell("settings", "put", "system", "user_rotation", String(value)) }
            if let value = Int(automatic) { _ = try? shell("settings", "put", "system", "accelerometer_rotation", String(value)) }
        }
        try shell("settings", "put", "system", "accelerometer_rotation", "0")
        for (name, value) in [("portrait", "0"), ("landscape", "1")] {
            try shell("settings", "put", "system", "user_rotation", value)
            pause(2)
            try review.screens(name) { shot in
                try launch()
                try shot("menu")
                try display.tap("Examples")
                try display.locate("Falling Vase", contains: true)
                try shot("project")
                try display.tap("2048")
                try display.locate("Game2048App", contains: true)
                _ = try editor()
                try shot("editor")
                try runGame()
                try shot("run")
                try launch()
                try display.tap("Project Options")
                try display.tap("New Project…")
                try display.locate("Create")
                try shot("new-project")
                try launch()
                try display.tap("Settings")
                try shot("settings")
            }
        }
    }

    func exercise(archive: URL, review: AndroidEvidence?, editOnly: Bool = false) throws {
        try verifyDevice()
        _ = try command(["install", "-r", archive.path])
        defer { display.close() }
        try reset()
        try shell("cmd", "uimode", "night", "no")
        var failures = [String]()
        func verify(_ name: String, _ action: () throws -> Void) {
            print("Checking \(name)…")
            do {
                if let review { try review.check(name, action) } else { try action() }
                print("Passed \(name)")
            } catch {
                let failure = "\(name) failed. \(error)"
                failures.append(failure)
                print(failure)
                if review == nil, let dir = try? ReviewFiles.temporary("android-failure") {
                    let shot = dir.appendingPathComponent("failure.png")
                    if let image = try? command(["exec-out", "screencap", "-p"]) {
                        try? image.write(to: shot, options: .withoutOverwriting)
                        print("Android screen in \(shot.path)")
                    }
                }
            }
        }
        if editOnly {
            verify("Keep edits on relaunch") { try editAndReopen(local: true, review: review) }
            try review?.finish()
            guard failures.isEmpty else { throw ReviewFailure(failures.joined(separator: "\n")) }
            return
        }
        if let review {
            do { try snapshots(review) }
            catch { failures.append("Snapshots failed. \(error)") }
            try reset()
        }
        for (product, expected) in Self.products {
            verify(product + " on the web") {
                try launch()
                try choose(product)
                try web(expected)
            }
            if product == "2048" {
                verify("2048 runs") {
                    try display.tap("Done")
                    try runGame()
                    try shell("input", "swipe", "300", "900", "800", "900", "200")
                    pause(1)
                    try checkLog()
                    try display.locate(Self.board, contains: true)
                }
            }
        }
        verify("New SwiftUI package") {
            try launch()
            try display.tap("Project Options")
            try display.tap("New Project…")
            try display.tap("Create")
            try display.locate("Run Product")
            try web("Hello, world!")
        }
        verify("Shared library, CLI and app") { try toolkit() }
        verify("Keep edits on relaunch") { try editAndReopen(review: review) }
        try review?.finish()
        guard failures.isEmpty else { throw ReviewFailure(failures.joined(separator: "\n")) }
    }
}
