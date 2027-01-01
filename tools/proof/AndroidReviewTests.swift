import Foundation
import Testing

@Test func androidOnlyOffersEnabledVisibleControlsFromThisApplication() {
    let xml = """
    <hierarchy>
        <node package="shaker" text="Pokédex" content-desc="Choose Product"
              bounds="[5,50][55,70]" enabled="true" />
        <node package="shaker" text="A" bounds="[0,0][0,0]" enabled="true" />
        <node package="shaker" text="B" bounds="[0,0][1,1]" enabled="false" />
        <node package="other" text="C" bounds="[0,0][1,1]" enabled="true" />
        <node package="shaker" text="D" bounds="[40,20][2,50]" enabled="true" />
    </hierarchy>
    """
    #expect(AndroidElement.read(Data(xml.utf8), package: "shaker") == [
        .init(title: "Pokédex", center: .init(x: 30, y: 60)),
        .init(title: "Choose Product", center: .init(x: 30, y: 60)),
    ])
    #expect(AndroidElement.read(Data(xml.dropLast(4).utf8), package: "shaker").isEmpty)
}

@Test func androidDoesNotTapTheLastScreenAfterAFailedDump() throws {
    var commands = [[String]]()
    var xml = Data("""
        <hierarchy><node package="shaker" text="Run Product"
        bounds="[0,0][10,16]" enabled="true" /></hierarchy>
        """.utf8)
    let display = AndroidDisplay(package: "shaker") { words in
        commands.append(words)
        return words.first == "cat" ? xml : Data()
    }
    let point = try display.locate("Run Product", seconds: 0)
    #expect(point == AndroidElement.Point(x: 5, y: 8))
    xml = Data()
    #expect(throws: AndroidReviewFailure.self) { try display.tap("Run Product", seconds: 0) }
    #expect(display.nodes.isEmpty)
    #expect(!commands.contains(where: { $0.contains("tap") }))
}

@Test func androidRequiresEachRunningProductBeforeRecordingIt() throws {
    var titles = [
        "Examples", "Examples", "Falling Vase", "2048", "Game2048App", "Run Product",
        "Swipe the board to merge tiles.", "Examples", "Project Options", "Open Examples",
        "Choose Product", "Pokedex", "Run Product", "Run Product", "Bulbasaur",
    ]
    var sequence = [String]()
    let display = AndroidDisplay(package: "shaker") { words in
        guard words.first == "cat" else { return Data() }
        guard !titles.isEmpty else { throw AndroidReviewFailure("Unexpected additional query") }
        let label = titles.removeFirst()
        sequence.append(label)
        return Data("""
            <hierarchy><node package="shaker" text="\(label)"
              bounds="[0,0][10,16]" enabled="true" /></hierarchy>
            """.utf8)
    }
    try display.review { name, _ in sequence.append(name) }
    #expect(titles.isEmpty)
    for (label, shot) in [("Swipe the board to merge tiles.", "game2048"), ("Bulbasaur", "pokedex")] {
        let index = try #require(sequence.firstIndex(of: shot))
        #expect(Array(sequence.prefix(index).suffix(2)) == ["Run Product", label])
    }
}

@Test func accessibleSourceCanBeSqueezedOutOrPaintedBlank() {
    var raw = Data([80, 0, 0, 0, 90, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
    raw.append(Data(repeating: 255, count: 80 * 90 * 4))
    let screen = AndroidElement.EditorFrame(left: 12, top: 20, right: 79, bottom: 90)
    #expect(!screen.showsSource(raw))
    // Several rows of dark pixels in the body of the source editor.
    for y in [25, 33, 50] {
        for x in 20..<50 {
            let offset = 16 + (80 * y + x) * 4
            raw[offset] = 20
            raw[offset + 1] = 10
            raw[offset + 2] = 40
        }
    }
    #expect(screen.showsSource(raw))
    #expect(!AndroidElement.EditorFrame(left: 66, top: 20, right: 79, bottom: 90).showsSource(raw))
    #expect(!screen.showsSource(raw.dropLast()))
    raw[8] = 99
    #expect(!screen.showsSource(raw))
}
