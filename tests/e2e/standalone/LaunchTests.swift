import CTestDisplay
import Foundation
import Glibc
import Testing

/// Real SDL windows on a private 24-bit Xvfb display. No access to the
/// current desktop, application preferences or a user's project directory.
@Suite(.serialized)
struct LaunchTests {
    @Test func roomOrbit() throws {
        try launch("LivingRoom") { window in
            var before = [UInt]()
            try window.wait("living room") { frame in
                before = frame.viewport
                return Set(before).count > 1500 && before.filter {
                    let red = $0 >> 16, green = $0 >> 8 & 255
                    return green > red + 30
                }.count > 400
            }
            var settled = [UInt]()
            try window.wait("refined room") { frame in
                guard frame.changed(since: before) else { return false }
                settled = frame.viewport
                return true
            }
            window.drag(580, 400, to: 734, 410)
            try window.wait("new camera angle") { $0.changed(since: settled) }
        }
    }

    @Test func watchAnimation() throws {
        try launch("PocketWatch") { window in
            var before = [UInt]()
            try window.wait("pocket watch") { frame in
                before = frame.viewport
                return Set(before).count > 800 && before.filter { $0 != 0xFFFFFF }.count > before.count * 3 / 4
            }
            try window.wait("animated dial and camera") { $0.changed(since: before) }
            window.tap(80, 768)   // Pause
            window.tap(1100, 766) // Reset
            try #require(resizeApplication(window.display, 390, 740) == 1)
            var firstDial = [UInt]()
            try window.wait("portrait watch and camera switch") { frame in
                let margin = frame.samples(x: 59..<80, y: 344..<532)
                firstDial = frame.samples(x: 100..<344, y: 325..<552)
                let toggle = frame.samples(x: 338..<415, y: 724..<763)
                return margin.allSatisfy { $0 & 255 > $0 >> 16 } &&
                    Set(firstDial).count > 500 && firstDial.filter { $0 >> 16 > ($0 & 255) + 35 }.count > 80 &&
                    toggle.filter { $0 >> 8 & 255 > ($0 >> 16) + 60 }.count > 25
            }
            try window.wait("refined portrait dial") { frame in
                let settled = frame.samples(x: 100..<344, y: 325..<552)
                return Set(settled).count > 500 && zip(firstDial, settled).filter { $0 != $1 }.count > settled.count / 5
            }
        }
    }

    @Test func vaseImpact() throws {
        try launch("FallingVase") { window in
            try window.wait("upright vase") { $0.glaze(x: 510..<700, y: 240..<530) > 1500 }
            window.drag(134, 751, to: 892, 751)
            try window.wait("impact") { frame in
                // Shards spread well beyond the silhouette of the intact vase.
                frame.glaze(x: 720..<870, y: 350..<630) > 150 && frame.glaze(x: 465..<620, y: 445..<570) > 150
            }
            window.tap(1100, 751) // Reset
            try #require(resizeApplication(window.display, 390, 740) == 1)
            try window.wait("portrait upright vase") { $0.glaze(x: 175..<298, y: 308..<475) > 1000 }
            window.drag(133, 642, to: 276, 642)
            try window.wait("portrait impact") { frame in
                frame.glaze(x: 302..<404, y: 362..<536) > 70 && frame.glaze(x: 150..<249, y: 426..<498) > 50
            }
        }
    }

    @Test func gameBoardAndSwipeHintFit() throws {
        try launch("Game2048") { window in
            for (width, height, board, hint) in [(1100, 720, 540, 782), (390, 614, 358, 601), (620, 390, 210, 452)] {
                if width != 1100 {
                    try #require(resizeApplication(window.display, Int32(width), Int32(height)) == 1)
                }
                try window.wait("board \(width)x\(height)") { frame in
                    let x = 40 + width / 2
                    let cells = frame.samples(x: x - board/2..<x + board/2, y: 222..<222 + board)
                    let hintText = frame.samples(x: x - 100..<x + 100, y: hint - 6..<hint + 6)
                    return cells.filter { $0 == 0xCCBFAD }.count > cells.count / 2 &&
                        hintText.filter { $0 > 0x605040 && $0 < 0xBFA98F }.count > 10
                }
            }
        }
    }

    @Test func plannerShowsCalendarColors() throws {
        try launch("DatePlanner") { window in
            try window.wait("four colored event markers") { frame in
                [270, 356, 480, 604].allSatisfy { y in
                    frame.samples(x: 53..<72, y: y - 10..<y + 10).filter {
                        let red = Int($0 >> 16), green = Int($0 >> 8 & 255), blue = Int($0 & 255)
                        return max(red, green, blue) - min(red, green, blue) > 40
                    }.count > 3
                }
            }
        }
    }

    @Test func typographyShowsTextAndLens() throws {
        try launch("LivingTypography") { window in
            try window.wait("text and blue lens") { frame in
                let page = frame.samples(x: 75..<1100, y: 170..<670)
                return page.filter { $0 < 0x303D50 }.count > 120 &&
                    page.filter { ($0 & 255) > ($0 >> 16) + 80 }.count > 500
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHAKER_LIVE_FEEDS"] == "1"))
    func storiesArePopulated() throws {
        try launch("HackerNews") { window in
            try window.wait("multiple ranked stories") { frame in
                [110, 260, 410, 560].allSatisfy { y in
                    frame.samples(x: 70..<680, y: y..<y + 150).filter { $0 == 0x262626 }.count > 50
                }
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHAKER_LIVE_FEEDS"] == "1"))
    func captionAndPhoto() throws {
        try launch("MemeCreator") { window in
            try window.wait("photo and caption") { frame in
                let photo = frame.samples(x: 65..<1115, y: 118..<380)
                let caption = frame.samples(x: 420..<760, y: 233..<266)
                return Set(photo).count > 2500 && caption.filter { $0 == 0xFFFFFF }.count > 80 &&
                    caption.filter { $0 < 0x181818 }.count > 200
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHAKER_LIVE_FEEDS"] == "1"))
    func searchReachesBeyondTheInitialBatch() throws {
        try launch("Pokedex", live: true) { window in
            try window.wait("initial sprites") { frame in
                // Only saturated artwork qualifies, never a pastel name badge.
                frame.samples(x: 60..<120, y: 200..<600).filter {
                    abs(Int($0 & 255) - Int($0 >> 16)) > 65
                }.count > 40
            }
            window.tap(220, 155)
            window.type("pikachu")
            try window.wait("single yellow sprite beyond first page") { frame in
                let sprite = frame.samples(x: 60..<120, y: 200..<270)
                let others = frame.samples(x: 60..<400, y: 300..<620)
                return sprite.filter { $0 >> 16 > 200 && ($0 & 255) < 120 }.count > 5 &&
                    others.allSatisfy { $0 == 0xFFFFFF }
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHAKER_LIVE_MAP"] == "1"))
    func mapTilesAndPinsPanTogether() throws {
        try launch("MapExplorer") { window in
            // In the initial San Francisco view the bay fills much of the
            // viewport. Both textured tiles and the red overlays must draw.
            try window.wait("OpenStreetMap tiles and pins") { frame in
                let colors = frame.samples(x: 80..<1100, y: 110..<550)
                return frame.hasTiles() && Set(colors).count > 1_000 && colors.filter {
                    let r = $0 >> 16 & 255, g = $0 >> 8 & 255, b = $0 & 255
                    return r > 130 && r < 195 && g > r + 20 && b > g && b < g + 35
                }.count > 2_000 && frame.pins(shift: 0)
            }
            window.drag(540, 340, to: 655, 340)
            try window.wait("panned landmarks") { $0.hasTiles() && $0.pins(shift: 115) && !$0.pins(shift: 0) }
            try #require(resizeApplication(window.display, 740, 390) == 1)
            try window.wait("compact map") { $0.hasTiles(compact: true) && $0.pins(shift: 115, compact: true) }
            window.tap(646, 415) // Reset
            try window.wait("reset map") { $0.hasTiles(compact: true) && $0.pins(shift: 0, compact: true) }
            window.tap(250, 454) // Pan
            window.tap(520, 454) // Left
            try window.wait("pan left") { $0.hasTiles(compact: true) && $0.pins(shift: 120, compact: true) }
        }
    }

    @Test func slalomStartAndSteer() throws {
        try launch("Slalom") { window in
            try window.wait("skier at the start") { $0.skier(at: 590) }
            window.tap(590, 485)
            window.drag(590, 430, to: 680, 430)
            try window.wait("steering to the right") { $0.skier(at: 655) && !$0.skier(at: 590) }
        }
    }

    @Test func pokedexSelectsADetail() throws {
        try launch("Pokedex") { window in
            // The offline fixture omits art. Its first row and detail page
            // should both show Bulbasaur's green initials badge.
            try window.wait("Pokédex rows") { $0.hasBulbasaurRow }
            window.tap(220, 155)
            window.type("zzz")
            try window.wait("clear an empty search") { frame in
                let clear = frame.samples(x: 55..<164, y: 240..<270)
                return clear.filter { ($0 & 255) > ($0 >> 16) + 100 }.count > 10 && !frame.hasBulbasaurRow
            }
            window.tap(108, 254)
            try window.wait("restored rows") { $0.hasBulbasaurRow }
            window.tap(208, 215)
            try window.wait("Pokédex detail") { frame in
                let badge = frame.samples(x: 520..<660, y: 245..<385)
                return badge.filter { $0 >> 8 & 255 > ($0 >> 16) + 20 }.count > 1000 &&
                    badge.filter { $0 < 0x303030 }.count > 40
            }
        }
    }
}

private func launch(_ path: String, live: Bool = false, exercise: (Window) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let server = Process(), pipe = Pipe()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/Xvfb")
    server.arguments = ["-displayfd", "1", "-screen", "0", "1180x900x24", "-nolisten", "tcp"]
    server.standardOutput = pipe
    try start(server)
    defer { stop(server) }
    let number = try #require(Int(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)))
    let name = ":\(number)"
    let display = try #require(XOpenDisplay(name))
    defer { XCloseDisplay(display) }
    let app = Process()
    app.executableURL = URL(fileURLWithPath: "tests/e2e/standalone/" + path)
    app.currentDirectoryURL = root
    var environment = [
        "DISPLAY": name, "HOME": root.path, "XDG_DATA_HOME": root.path + "/data", "PATH": "/usr/bin:/bin",
        "LANG": "C.UTF-8", "LIBGL_ALWAYS_SOFTWARE": "1", "LP_NUM_THREADS": "2",
        "ISO_DRIVER": "none",
    ]
    if path == "Pokedex" && !live { environment["ISO_SHAKER_CANNED_NETWORK"] = "1" }
    app.environment = environment
    try start(app)
    defer { stop(app) }
    try exercise(Window(display: display, app: app))
}

// Swift Testing may run a test on a thread with SIGTERM blocked. Let
// each private child handle termination and reap it before leaving the test.
private func start(_ child: Process) throws {
    var signals = sigset_t(), previous = sigset_t()
    sigemptyset(&signals)
    sigaddset(&signals, SIGTERM)
    pthread_sigmask(SIG_UNBLOCK, &signals, &previous)
    defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
    try child.run()
}

private func stop(_ child: Process) {
    guard child.isRunning else { return }
    child.terminate()
    for _ in 0..<25 where child.isRunning { Thread.sleep(forTimeInterval: 0.02) }
    if child.isRunning { kill(child.processIdentifier, SIGKILL) }
    child.waitUntilExit()
}

private struct Window {
    let display: OpaquePointer
    let app: Process

    func type(_ text: String) {
        for character in text {
            let code = UInt32(XKeysymToKeycode(display, XStringToKeysym(String(character))))
            XTestFakeKeyEvent(display, code, 1, 110)
            XTestFakeKeyEvent(display, code, 0, 20)
        }
        XSync(display, 0)
    }

    func tap(_ x: Int32, _ y: Int32) { drag(x, y, to: x, y) }

    func drag(_ x: Int32, _ y: Int32, to endX: Int32, _ endY: Int32) {
        XTestFakeMotionEvent(display, 0, x, y, 0)
        XTestFakeButtonEvent(display, 1, 1, 50)
        if x != endX || y != endY {
            for step: Int32 in 1...10 {
                XTestFakeMotionEvent(display, 0, x + (endX - x) * step / 10, y + (endY - y) * step / 10, 50)
            }
        }
        XTestFakeButtonEvent(display, 1, 0, 50)
        XSync(display, 0)
    }

    func wait(_ description: String, until ready: (Frame) -> Bool) throws {
        let deadline = Date().addingTimeInterval(12)
        while true {
            try #require(app.isRunning)
            let image = try #require(XGetImage(display, XDefaultRootWindow(display), 0, 0, 1180, 900, UInt.max, ZPixmap))
            let matches = ready(Frame(image: image))
            let timedOut = Date() >= deadline
            if (matches || timedOut), let root = ProcessInfo.processInfo.environment["TEST_UNDECLARED_OUTPUTS_DIR"] {
                let name = (app.executableURL?.lastPathComponent ?? "App") + "-" + description + ".png"
                let url = URL(fileURLWithPath: root).appendingPathComponent(name)
                #expect(saveCapture(image, url.path) != 0)
            }
            XDestroyImage(image)
            if matches { return }
            try #require(!timedOut, "Timed out waiting for \(description)")
            Thread.sleep(forTimeInterval: 0.15)
        }
    }
}

private struct Frame {
    let image: UnsafeMutablePointer<XImage>

    func samples(x: Range<Int>, y: Range<Int>) -> [UInt] {
        var result: [UInt] = []
        for row in stride(from: y.lowerBound, to: y.upperBound, by: 3) {
            for column in stride(from: x.lowerBound, to: x.upperBound, by: 3) {
                result.append(XGetPixel(image, Int32(column), Int32(row)) & 0xFFFFFF)
            }
        }
        return result
    }

    /// Keep controls outside the sampled region. Updating a time label or
    /// moving a slider should never count as drawing a new frame.
    var viewport: [UInt] { samples(x: 90..<1080, y: 135..<645) }

    func changed(since prior: [UInt]) -> Bool {
        let current = viewport
        return Set(current).count > 800 && zip(prior, current).filter { $0 != $1 }.count > current.count / 5
    }

    func glaze(x: Range<Int>, y: Range<Int>) -> Int {
        samples(x: x, y: y).filter {
            let red = $0 >> 16, green = $0 >> 8 & 255, blue = $0 & 255
            return green > red + 45 && blue > red + 45
        }.count
    }

    // A partially loaded map can show pins and water on an otherwise
    // blank view. Reject any missing tile-sized area in either viewport.
    func hasTiles(compact: Bool = false) -> Bool {
        for y in stride(from: 103, to: compact ? 330 : 658, by: 60) {
            for x in stride(from: 52, to: compact ? 720 : 1080, by: 60) {
                let region = samples(x: x..<x + 60, y: y..<y + 60)
                if region.filter({ $0 == 0xFFFFFF }).count > region.count * 9 / 10 { return false }
            }
        }
        return true
    }

    func pins(shift: Int, compact: Bool = false) -> Bool {
        let center = compact ? (410, 239) : (590, 404)
        return [(-80, -66), (35, -82), (95, 0)].allSatisfy { dx, dy in
            let x = center.0 + shift + dx, y = center.1 + dy
            return samples(x: x - 20..<x + 20, y: y - 20..<y + 20).filter {
                ($0 >> 16) > 220 && ($0 >> 8 & 255) < 100 && ($0 & 255) < 100
            }.count > 6
        }
    }

    func skier(at x: Int) -> Bool {
        samples(x: x - 30..<x + 30, y: 574..<624).filter { $0 == 0xFC492A }.count > 10
    }

    var hasBulbasaurRow: Bool {
        let badge = samples(x: 60..<110, y: 210..<262)
        let name = samples(x: 120..<235, y: 216..<240)
        return badge.filter { $0 >> 8 & 255 > ($0 >> 16) + 20 }.count > 100 &&
            name.filter { $0 == 0x262626 }.count > 10
    }
}
