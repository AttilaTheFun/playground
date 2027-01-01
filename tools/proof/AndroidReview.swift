import Foundation
import FoundationXML

/// A single accessibility snapshot. Never re-use a tap point across transitions.
struct AndroidElement: Equatable {
    struct Point: Equatable {
        let x, y: Int
    }

    let title: String
    let center: Point

    struct EditorFrame {
        let left, top, right, bottom: Int

        /// Android's raw screencap has a little-endian width, height and pixel
        /// format, followed on newer versions by the display colour space.
        /// Inspect the actual text region before cropping the status bar.
        private func inspect(_ pixels: Data, _ test: (UnsafeRawBufferPointer, Int, Int, Int) -> Bool) -> Bool {
            guard pixels.count >= 12 else { return false }
            return pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
                func header(_ offset: Int) -> Int {
                    Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
                }
                let width = header(0), height = header(4)
                guard (1...8192).contains(width), (1...8192).contains(height),
                      header(8) == 1 || header(8) == 2,
                      left >= 0, top >= 0, right <= width, bottom <= height,
                      right > left, bottom > top else { return false }
                let start = bytes.count - width * height * 4
                guard start == 12 || start == 16 else { return false }
                return test(bytes, width, height, start)
            }
        }

        func showsSource(_ pixels: Data) -> Bool {
            inspect(pixels) { bytes, width, height, start in
                guard right - left >= max(16, width / 2), bottom - top >= max(16, height / 6) else { return false }
                // The proof launches in light mode. Ignore borders, the caret
                // and single stray rows. Require ink in multiple regions.
                var lines = 0, onLine = false
                for y in (top + 3)..<(bottom - 3) {
                    var ink = 0
                    for x in (left + 3)..<(right - 3) {
                        let p = start + (width * y + x) * 4
                        if Int(bytes[p]) + Int(bytes[p + 1]) + Int(bytes[p + 2]) < 420 {
                            ink += 1
                            if ink == 10 { break }
                        }
                    }
                    if ink == 10 {
                        if !onLine { lines += 1 }
                        if lines >= 3 { return true }
                        onLine = true
                    } else { onLine = false }
                }
                return false
            }
        }

        /// UI Automator can expose text on a completely black WebView.
        /// Look for contrasting glyph strokes inside that label's bounds,
        /// ignoring the edges, toolbar, URL and other application chrome.
        func showsLabel(_ pixels: Data) -> Bool {
            inspect(pixels) { bytes, width, _, start in
                guard right - left >= 12, bottom - top >= 8 else { return false }
                var rows = 0
                for y in (top + 1)..<(bottom - 1) {
                    var changes = 0
                    for x in (left + 2)..<(right - 1) {
                        let p = start + (width * y + x) * 4
                        let r = abs(Int(bytes[p]) - Int(bytes[p - 4]))
                        let g = abs(Int(bytes[p + 1]) - Int(bytes[p - 3]))
                        let b = abs(Int(bytes[p + 2]) - Int(bytes[p - 2]))
                        if r + g + b >= 96 {
                            changes += 1
                            if changes >= 6 { break }
                        }
                    }
                    if changes >= 6 { rows += 1 }
                    if rows >= 3 { return true }
                }
                return false
            }
        }
    }

    private final class Hierarchy: NSObject, XMLParserDelegate {
        let package: String
        var elements = [AndroidElement]()
        var editor: EditorFrame?
        var webLabels: [String: [EditorFrame]] = [:]
        private var webViews: [(depth: Int, frame: EditorFrame)] = []
        private var depth = 0

        init(package: String) { self.package = package }

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            depth += 1
            guard name == "node", attributes["enabled"] == "true", attributes["package"] == package,
                  let bounds = attributes["bounds"],
                  let frame = bounds.wholeMatch(of: /\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]/),
                  let left = Int(frame.1), let top = Int(frame.2),
                  let right = Int(frame.3), let bottom = Int(frame.4),
                  left < right, top < bottom else { return }
            let area = EditorFrame(left: left, top: top, right: right, bottom: bottom)
            if attributes["class"] == "android.widget.EditText",
               attributes["text"]?.contains("Game2048App") == true {
                editor = area
            }
            let center = Point(x: left + (right - left) / 2, y: top + (bottom - top) / 2)
            for key in ["text", "content-desc"] {
                if let title = attributes[key], !title.isEmpty {
                    elements.append(AndroidElement(title: title, center: center))
                    if !webViews.isEmpty, webViews.allSatisfy({
                        left >= $0.frame.left && top >= $0.frame.top && right <= $0.frame.right && bottom <= $0.frame.bottom
                    }) {
                        webLabels[title, default: []].append(area)
                    }
                }
            }
            if attributes["class"] == "android.webkit.WebView" { webViews.append((depth, area)) }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if webViews.last?.depth == depth { webViews.removeLast() }
            depth -= 1
        }
    }

    static func webLabels(_ title: String, in xml: Data, package: String) -> [EditorFrame] {
        parse(xml, package: package)?.webLabels[title] ?? []
    }

    static func sourceFrame(in xml: Data, package: String) -> EditorFrame? {
        parse(xml, package: package)?.editor
    }

    static func read(_ xml: Data, package: String) -> [AndroidElement] {
        parse(xml, package: package)?.elements ?? []
    }

    private static func parse(_ xml: Data, package: String) -> Hierarchy? {
        let parser = XMLParser(data: xml)
        let tree = Hierarchy(package: package)
        parser.delegate = tree
        parser.shouldResolveExternalEntities = false
        return parser.parse() ? tree : nil
    }
}

struct AndroidReviewFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

final class AndroidDisplay {
    typealias Point = AndroidElement.Point
    typealias Capture = (String, String) throws -> Void
    let package: String
    let shell: ([String]) throws -> Data
    let dump = "/sdcard/shaker-ui-\(UUID().uuidString).xml"
    private(set) var current = Data()
    private(set) var nodes = [AndroidElement]()

    init(package: String, shell: @escaping ([String]) throws -> Data) {
        self.package = package
        self.shell = shell
    }

    private func refresh() throws {
        nodes = []
        current = Data()
        _ = try shell(["rm", "-f", dump])
        // A busy window occasionally makes UI Automator fail with no tree.
        // A partial tree or a stale file must never authorize a tap.
        guard (try? shell(["uiautomator", "dump", dump])) != nil,
              let xml = try? shell(["cat", dump]) else { return }
        current = xml
        nodes = AndroidElement.read(xml, package: package)
    }

    func find(_ text: String, seconds: Int = 30, contains: Bool = false) throws -> Point? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        repeat {
            try refresh()
            if let entry = nodes.first(where: { contains ? $0.title.contains(text) : $0.title == text }) {
                return entry.center
            }
            if ContinuousClock.now >= deadline { return nil }
            Thread.sleep(forTimeInterval: 0.25)
        } while true
    }

    @discardableResult
    func locate(_ text: String, seconds: Int = 30, contains: Bool = false) throws -> Point {
        guard let point = try find(text, seconds: seconds, contains: contains) else {
            throw AndroidReviewFailure("Shaker did not show \(text.debugDescription) within \(seconds) s")
        }
        return point
    }

    func tap(_ text: String, seconds: Int = 30) throws {
        try tap(locate(text, seconds: seconds))
    }

    func checkWebContent(_ title: String, seconds: Int = 180, capture: () throws -> Data) throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        var blank = 0
        repeat {
            try refresh()
            let labels = AndroidElement.webLabels(title, in: current, package: package)
            if !labels.isEmpty {
                let pixels = try capture()
                if labels.contains(where: { $0.showsLabel(pixels) }) { return }
                blank += 1
                if blank >= 4 { break }
            }
            if ContinuousClock.now >= deadline { break }
            Thread.sleep(forTimeInterval: 0.5)
        } while true
        if blank > 0 {
            throw AndroidReviewFailure("WebView exposed \(title.debugDescription) without visible text in its bounds")
        }
        throw AndroidReviewFailure("WebView did not show \(title.debugDescription) within \(seconds) s")
    }

    private func tap(_ point: Point) throws {
        _ = try shell(["input", "tap", String(point.x), String(point.y)])
    }

    private func launch() throws {
        _ = try shell(["am", "force-stop", package])
        _ = try shell(["am", "start", "-W", "-n", package + "/.MainActivity",
                       "--es", "ISO_SHAKER_CANNED_NETWORK", "1"])
        try locate("Examples", seconds: 90)
    }

    func choose(_ product: String) throws {
        try tap("Choose Product")
        for _ in 0..<4 {
            if let point = try find(product, seconds: 4) {
                try tap(point)
                try locate("Run Product")
                return
            }
            let otherProducts: Set<String> = [
                "2048", "FallingVase", "DatePlanner", "MemeCreator", "PocketWatch",
                "MapExplorer", "LivingRoom", "HackerNews", "Slalom", "LivingTypography",
            ]
            let rows = nodes.filter { otherProducts.contains($0.title) }.map(\.center).sorted { $0.y < $1.y }
            guard let first = rows.first, let last = rows.last, first.y < last.y else { break }
            _ = try shell(["input", "swipe", String(last.x), String(last.y),
                           String(last.x), String(first.y), "320"])
        }
        throw AndroidReviewFailure("No \(product) in the product menu")
    }

    func review(capture: Capture) throws {
        try launch()
        try capture("projects", "Projects")
        try tap("Examples")
        try locate("Falling Vase", contains: true)
        try capture("project", "Editors in Examples")
        try tap("2048")
        try locate("Game2048App", contains: true)
        try capture("editor", "Swift source for 2048")
        try tap("Run Product")
        try locate("Swipe the board to merge tiles.", seconds: 180, contains: true)
        try capture("game2048", "2048, built here and running")
        try launch()
        try tap("Project Options")
        try tap("Open Examples")
        try choose("Pokedex")
        try tap("Run Product")
        try locate("Bulbasaur", seconds: 180, contains: true)
        try capture("pokedex", "The Pokédex, built here and running")
    }

    func close() {
        _ = try? shell(["rm", "-f", dump])
        _ = try? shell(["am", "force-stop", package])
    }
}
