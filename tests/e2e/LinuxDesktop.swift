import CTestDisplay
import Foundation
import Glibc
import Testing

/// A fresh instance of the bundled Linux application. No ambient home,
/// display, clipboard, compiler configuration or project is inherited.
struct LinuxDesktop {
    let home: URL
    let executable: URL
    private let display: OpaquePointer
    private let app: Process

    static func run(_ exercise: (LinuxDesktop) throws -> Void) throws {
        let home = URL(fileURLWithPath: "/tmp/shaker-\(UUID().uuidString.lowercased())")
        try FileManager.default.createDirectory(
            at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: home) }

        let server = Process(), pipe = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/Xvfb")
        server.arguments = ["-displayfd", "1", "-screen", "0", "1180x900x24", "-nolisten", "tcp"]
        server.standardOutput = pipe
        try server.startChild()
        defer { server.stopChild() }
        let address = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
        let number = try #require(Int(address.trimmingCharacters(in: .whitespacesAndNewlines)))
        // Xvfb can log rejected display numbers on stderr. Only its successful
        // -displayfd reply goes to the test driver and to this app.
        let name = ":\(number)"
        let display = try #require(XOpenDisplay(name))
        defer { XCloseDisplay(display) }

        let app = Process()
        let executable = URL(fileURLWithPath: "linux/shaker_linux_application/shaker_linux_application_bin")
        let runfiles = try #require(ProcessInfo.processInfo.environment["TEST_SRCDIR"])
        app.executableURL = executable
        app.currentDirectoryURL = home
        app.environment = [
            "DISPLAY": name, "HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8",
            // Foundation's Downloads URL otherwise uses the login user's home.
            "CFFIXED_USER_HOME": home.path,
            "XDG_DATA_HOME": home.path + "/.local/share", "LIBGL_ALWAYS_SOFTWARE": "1",
            "LP_NUM_THREADS": "2", "RUNFILES_DIR": runfiles,
            "SDL_AUDIODRIVER": "dummy", // Exercise SDL queueing without an audio device.
        ]
        try app.startChild()
        defer { app.stopChild() }
        let desktop = LinuxDesktop(home: home, executable: executable, display: display, app: app)
        try desktop.wait("first launch and the project toolbar", seconds: 45) {
            let installed = FileManager.default.fileExists(
                atPath: home.path + "/.local/share/shaker/Projects/Examples/Package.swift")
            return try installed && desktop.hasToolbar()
        }
        try desktop.settled("first launch")
        try exercise(desktop)
    }

    // The package is on disk before the first frame. Wait for actual controls
    // in the area we are about to click, excluding the window borders.
    private func hasToolbar() throws -> Bool {
        let frame = try #require(XGetImage(display, XDefaultRootWindow(display), 50, 100, 300, 24, UInt.max, ZPixmap))
        defer { XDestroyImage(frame) }
        var low = 255, high = 0
        for y: Int32 in 0..<24 {
            for x: Int32 in 0..<300 {
                let green = Int(XGetPixel(frame, x, y) >> 8 & 255)
                low = min(green, low)
                high = max(green, high)
                if high - low > 50 { return true }
            }
        }
        return false
    }

    func wait(_ description: String, seconds: Double = 30, until ready: () throws -> Bool) throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while true {
            try #require(app.isRunning, "Shaker exited while waiting for \(description)")
            if try ready() { return }
            let timedOut = ContinuousClock.now >= deadline
            if timedOut, let root = ProcessInfo.processInfo.environment["TEST_UNDECLARED_OUTPUTS_DIR"],
               let frame = XGetImage(display, XDefaultRootWindow(display), 0, 0, 1180, 900, UInt.max, ZPixmap) {
                defer { XDestroyImage(frame) }
                let url = URL(fileURLWithPath: root).appendingPathComponent(home.lastPathComponent + ".png")
                #expect(saveCapture(frame, url.path) != 0)
            }
            try #require(!timedOut, "Timed out waiting for \(description)")
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// This display always has a single, centered 1100 x 720 app window.
    /// XGetImage omits the X pointer. Ignore a blinking insertion caret,
    /// but treat any wider or taller change as an unsettled window.
    private func window() throws -> Data {
        let image = try #require(XGetImage(display, XDefaultRootWindow(display), 40, 90, 1100, 720, UInt.max, ZPixmap))
        defer { XDestroyImage(image) }
        try #require(image.pointee.bits_per_pixel == 32 && image.pointee.bytes_per_line == 4400)
        return Data(bytes: image.pointee.data, count: 4400 * 720)
    }

    private func unchanged(_ a: Data, _ b: Data) -> Bool {
        if a == b { return true }
        return a.withUnsafeBytes { first in
            b.withUnsafeBytes { second in
                let x = first.bindMemory(to: UInt32.self), y = second.bindMemory(to: UInt32.self)
                var left = 1100, right = -1, top = 720
                for row in 0..<720 {
                    let start = 1100 * row
                    if memcmp(x.baseAddress! + start, y.baseAddress! + start, 4400) == 0 { continue }
                    top = min(top, row)
                    if row - top >= 40 { return false }
                    for col in 0..<1100 where x[start + col] != y[start + col] {
                        left = min(left, col)
                        right = max(right, col)
                        if right - left >= 3 { return false }
                    }
                }
                return true
            }
        }
    }

    func settled(_ page: String) throws {
        var previous: Data?
        try wait("a settled \(page)", seconds: 6) {
            let frame = try window()
            defer { previous = frame }
            return previous.map { unchanged($0, frame) } ?? false
        }
    }

    /// Locate the rendered label in its own band. The template list and the
    /// editor use system fonts, so row heights differ across Linux images.
    /// Avoid brittle top-edge clicks and don't type into a sheet still opening.
    func label(_ name: String, _ xs: ClosedRange<Int32>, _ ys: ClosedRange<Int32>,
               action: Bool = false, ink: Int = 100, seconds: Double = 10) throws -> Int32 {
        var centre: Int32 = 0, samples = 0
        try wait(name, seconds: seconds) {
            let frame = try #require(XGetImage(display, XDefaultRootWindow(display), xs.lowerBound, ys.lowerBound,
                                               UInt32(xs.count), UInt32(ys.count), UInt.max, ZPixmap))
            defer { XDestroyImage(frame) }
            var rows = [Int32]()
            for y in ys {
                var count = 0
                for x in xs {
                    let rgb = XGetPixel(frame, x - xs.lowerBound, y - ys.lowerBound)
                    let r = Int(rgb >> 16 & 255), g = Int(rgb >> 8 & 255), b = Int(rgb & 255)
                    if action ? b > 190 && b > r + 95 && g > 70 : max(r, g, b) < ink { count += 1 }
                }
                if count >= 2 { rows.append(y) }
            }
            guard rows.count >= 4, let first = rows.first, let last = rows.last else {
                samples = 0
                return false
            }
            let current = (first + last) / 2
            samples = current == centre ? samples + 1 : 1
            centre = current
            return samples >= 3
        }
        return centre
    }

    func click(_ x: Int32, _ y: Int32) {
        XTestFakeMotionEvent(display, 0, x, y, 0)
        XTestFakeButtonEvent(display, 1, 1, 45)
        XTestFakeButtonEvent(display, 1, 0, 45)
        XSync(display, 0)
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// Send exactly one click. Only the observation is retried.
    func click(_ x: Int32, _ y: Int32, on control: String, expecting effect: String,
               _ visible: () throws -> Bool) throws {
        click(x, y)
        try wait("\(effect) (the click on \(control) had no effect)", seconds: 6, until: visible)
        try settled(effect)
    }

    @discardableResult
    func click(_ x: Int32, _ y: Int32, on control: String, shows name: String,
               _ xs: ClosedRange<Int32>, _ ys: ClosedRange<Int32>, action: Bool = false) throws -> Int32 {
        click(x, y)
        let row = try label("\(name) (the click on \(control) had no effect)", xs, ys, action: action, seconds: 6)
        try settled(name)
        return row
    }

    /// For transitions without a unique label, require the window to change.
    func click(_ x: Int32, _ y: Int32, on control: String) throws {
        let before = try window()
        try click(x, y, on: control, expecting: "a change after \(control)") { !unchanged(before, try window()) }
    }

    func backToProject() throws {
        try click(90, 109, on: "Back to Project", shows: "Refresh Files", 734...852, 313...359, action: true)
    }

    func scrollDown(_ x: Int32, _ y: Int32, steps: Int) {
        scroll(x, y, button: 5, steps: steps)
    }

    func scrollUp(_ x: Int32, _ y: Int32, steps: Int) {
        scroll(x, y, button: 4, steps: steps)
    }

    private func scroll(_ x: Int32, _ y: Int32, button: UInt32, steps: Int) {
        XTestFakeMotionEvent(display, 0, x, y, 0)
        for _ in 0..<steps {
            XTestFakeButtonEvent(display, button, 1, 65)
            XTestFakeButtonEvent(display, button, 0, 65)
        }
        XSync(display, 0)
        Thread.sleep(forTimeInterval: 0.3)
    }

    func drag(_ x: Int32, _ y: Int32, to endX: Int32, _ endY: Int32) {
        XTestFakeMotionEvent(display, 0, x, y, 0)
        XTestFakeButtonEvent(display, 1, 1, 55)
        for step: Int32 in 1...8 {
            XTestFakeMotionEvent(display, 0, x + (endX - x) * step / 8, y + (endY - y) * step / 8, 75)
        }
        XTestFakeButtonEvent(display, 1, 0, 50)
        XSync(display, 0)
        Thread.sleep(forTimeInterval: 0.4)
    }

    /// Fixture names use ASCII letters and unshifted punctuation.
    func type(_ text: String) throws {
        for byte in text.utf8 {
            if (65...90).contains(byte) {
                try press("Shift_L", String(UnicodeScalar(byte + 32)))
                continue
            }
            let key = XKeysymToKeycode(display, UInt(byte))
            try #require(key != 0)
            try #require(XTestFakeKeyEvent(display, UInt32(key), 1, 20) != 0)
            try #require(XTestFakeKeyEvent(display, UInt32(key), 0, 20) != 0)
        }
        XSync(display, 0)
        Thread.sleep(forTimeInterval: 0.25)
    }

    func press(_ keys: String...) throws {
        let codes = keys.map { UInt32(XKeysymToKeycode(display, XStringToKeysym($0))) }
        try #require(!codes.contains(0))
        for code in codes { try #require(XTestFakeKeyEvent(display, code, 1, 20) != 0) }
        for code in codes.reversed() { try #require(XTestFakeKeyEvent(display, code, 0, 20) != 0) }
        XSync(display, 0)
        Thread.sleep(forTimeInterval: 0.15)
    }

    func open(_ project: URL) throws {
        try click(318, 111, on: "Open Swift Project", shows: "Close on the folder sheet",
                  316...370, 127...162, action: true)
        click(420, 249)
        try type(project.path)
        try click(339, 283, on: "Open \(project.lastPathComponent)",
                  shows: "Refresh Files", 734...852, 313...359, action: true)
    }

    /// Count dark pixels per column in a single X11 snapshot. Separate
    /// requests for each pixel can miss a moving playhead entirely.
    func inkColumns(_ xs: ClosedRange<Int32>, _ ys: ClosedRange<Int32>, ink: Int = 100) throws -> [Int] {
        let frame = try #require(XGetImage(display, XDefaultRootWindow(display), xs.lowerBound, ys.lowerBound,
                                           UInt32(xs.count), UInt32(ys.count), UInt.max, ZPixmap))
        defer { XDestroyImage(frame) }
        return xs.map { x in
            var count = 0
            for y in ys {
                let rgb = XGetPixel(frame, x - xs.lowerBound, y - ys.lowerBound)
                if max(Int(rgb >> 16 & 255), Int(rgb >> 8 & 255), Int(rgb & 255)) < ink { count += 1 }
            }
            return count
        }
    }

    /// Read only the requested point from this test's 24-bit Xvfb display.
    func pixel(_ x: Int32, _ y: Int32) throws -> (red: Int, green: Int, blue: Int) {
        let root = XDefaultRootWindow(display)
        let image = try #require(XGetImage(display, root, x, y, 1, 1, UInt.max, ZPixmap))
        defer { XDestroyImage(image) }
        let value = Int(XGetPixel(image, 0, 0))
        return (value >> 16 & 255, value >> 8 & 255, value & 255)
    }

    func quadrants() throws -> [Int] {
        var colors = [Int]()
        for y: Int32 in [255, 475] {
            for x: Int32 in [365, 820] {
                let (r, g, b) = try pixel(x, y)
                colors.append((r > 130 ? 4 : 0) + (g > 130 ? 2 : 0) + (b > 130 ? 1 : 0))
            }
        }
        return colors
    }
}

extension Process {
    // Swift Testing may run on a thread that blocks SIGTERM. Let each
    // private child handle it, then restore the caller's mask.
    func startChild() throws {
        var signals = sigset_t(), previous = sigset_t()
        sigemptyset(&signals)
        sigaddset(&signals, SIGTERM)
        pthread_sigmask(SIG_UNBLOCK, &signals, &previous)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
        try run()
    }

    func stopChild() {
        guard isRunning else { return }
        terminate()
        for _ in 0..<50 where isRunning { Thread.sleep(forTimeInterval: 0.02) }
        if isRunning { kill(processIdentifier, SIGKILL) }
        waitUntilExit()
    }
}

/// Content-only package. Opening it must never resolve the local dependency.
struct ArtFixture {
    let root: URL
    let image: URL
    let bitmap: URL

    init(home: URL, studio: Bool = false) throws {
        root = home.appendingPathComponent("art")
        let target = root.appendingPathComponent("Sources/Art")
        image = target.appendingPathComponent("Cover.swift")
        bitmap = target.appendingPathComponent("Resources/Cover.bmp")
        try FileManager.default.createDirectory(at: bitmap.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
        // swift-tools-version: 6.2
        import PackageDescription
        let package = Package(
            name: "Art",
            products: [.library(name: "Art", targets: ["Art"])],
            dependencies: [.package(path: "../shaker")],
            targets: [
                .target(name: "Art", dependencies: [
                    .product(name: "ShakerEditor", package: "shaker"),
                    .product(name: "ShakerMedia", package: "shaker")
                ], resources: [.process("Resources")])
            ]
        )

        """.utf8).write(to: root.appendingPathComponent("Package.swift"))
        let editors = studio ? ".image, .studio" : ".image"
        try Data("""
        import ShakerEditorDescription
        let editors = EditorConfiguration(editors: [\(editors)], navigator: .content)

        """.utf8).write(to: root.appendingPathComponent("Editor.swift"))
        try Data("""
        import ShakerEditor
        import ShakerMedia

        #Editor("Image") {
            ImageRecipe(
                source: .resource("Sources/Art/Resources/Cover.bmp"),
                effects: [
                    .crop(x: 32, y: 27, width: 416, height: 234),
                    .contrast(1.03),
                ],
                frozen: nil
            )
        }

        """.utf8).write(to: image)
        try Self.quadrantsBMP().write(to: bitmap)
    }

    private static func quadrantsBMP() -> Data {
        // Independent BMP fixture. Each 24-bit row is already word-aligned.
        let width = 480, height = 288
        let bytes = width * height * 3
        var data = Data("BM".utf8)
        for field: Int in [54 + bytes, 0, 54, 40, width, height, 24 << 16 | 1, 0, bytes, 0, 0, 0, 0] {
            withUnsafeBytes(of: UInt32(field).littleEndian) { data.append(contentsOf: $0) }
        }
        // Bottom-up BGR pixels. Blue and yellow, then red and green.
        let colors: [[UInt8]] = [[235, 15, 15], [15, 235, 235], [15, 15, 235], [15, 235, 15]]
        for row in 0..<height {
            for column in 0..<width {
                let index = (row < height / 2 ? 0 : 2) + (column < width / 2 ? 0 : 1)
                data.append(contentsOf: colors[index])
            }
        }
        return data
    }
}

extension URL {
    func text() throws -> String { try String(contentsOf: self, encoding: .utf8) }
}
