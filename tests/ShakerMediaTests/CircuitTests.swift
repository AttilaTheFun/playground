import Foundation
import ShakerMedia
import Testing

@Test func indicatorBoardLiteralsAndPlacements() throws {
    let template = CircuitDesign.sampleDeclaration
    #expect(template.contains("import ShakerMedia"))
    #expect(template.contains("@Editable struct IndicatorBoard: CircuitLayout"))
    #expect(template.contains("#Editor(\"Signal Indicator\") { IndicatorBoard() }"))
    #expect(template.contains("range: 30...80"))
    let initial = CircuitDesign()
    for (name, value) in initial.values {
        #expect(template.contains("var \(name): Int = \(value)") || template.contains("var \(name): String = \"\(value)\""))
    }
    #expect(initial.issues.isEmpty)
    #expect(CircuitDesign(values: initial.values) == initial)
    #expect(initial.traces.map(\.name) == ["SIGNAL", "LED_A", "GND"])
    let moved = try #require(initial.moving(.resistor, x: 30, y: 12))
    #expect(moved.issues.isEmpty)
    #expect(moved.values.keys.filter { moved.values[$0] != initial.values[$0] }.sorted() == ["r1X", "r1Y"])
    #expect(moved.traces[0].route.last == moved.component(.resistor).first)
    #expect(moved.traces[1].route.first == moved.component(.resistor).second)
    #expect(moved.traces[2] == initial.traces[2])
    #expect(moved.traces[0].length == 19)
    #expect(moved.moving(.resistor, x: -1, y: 2) == nil)
    #expect(moved.changing("ohms", to: "10") == nil)
    #expect(moved.changing("traceMicrons", to: "NaN") == nil)
    #expect(moved.changing("signal", to: "<script>") == nil)
    #expect(moved.changing("ground", to: "=SUM(A1)") == nil)
    #expect(moved.changing("color", to: "Purple") == nil)
    #expect(CircuitDesign.validationMessage(for: [:])?.contains("width") == true)
}

@Test func boardGeometryIssuesCanBeEditedButNeverExported() throws {
    let board = CircuitDesign()
    let crossing = try #require(board.changing("returnY", to: "10"))
    let collision = try #require(board.moving(.resistor, x: 9, y: 16))
    let outside = try #require(board.changing("width", to: "38"))
    let duplicate = try #require(board.changing("drive", to: "signal"))
    for (invalid, detail) in [(crossing, "copper"), (collision, "between"), (outside, "inside"), (duplicate, "different")] {
        #expect(invalid.issues.contains(where: { $0.contains(detail) }))
        #expect(invalid.exports.isEmpty)
        #expect(CircuitDesign.validationMessage(for: invalid.values) == nil)
    }
    #expect(crossing.changing("returnY", to: "26") == board)
}

@Test func boardExportsMatchOneEditedDesign() throws {
    let board = try #require(CircuitDesign().moving(.led, x: 43, y: 18)?
        .changing("color", to: "Amber")?.changing("drive", to: "STATUS")?
        .changing("ohms", to: "620")?.changing("traceMicrons", to: "450"))
    let files = Dictionary(uniqueKeysWithValues: board.exports.map { ($0.name, $0.data) })
    #expect(files.count == 3)
    let svg = String(decoding: try #require(files["Board.svg"]), as: UTF8.self)
    #expect(svg.contains("width=\"54mm\""))
    #expect(svg.contains("stroke-width=\"0.45\""))
    #expect(svg.contains("D1 · Amber"))
    #expect(svg.contains(">A</text>") && svg.contains(">K</text>"))
    #expect(svg.contains("STATUS · R1.2 to D1.A"))
    let csv = String(decoding: try #require(files["Parts.csv"]), as: UTF8.self)
    #expect(csv.contains("D1,Indicator LED,Amber,43,18\r\n"))
    #expect(csv.contains("R1,Series resistor,620 Ω,26,10\r\n"))
    struct Netlist: Decodable {
        struct Net: Decodable {
            let name: String
            let pins: [String]
            let route: [[Double]]
        }
        let units: String
        let traceWidth: Double
        let nets: [Net]
    }
    let nets = try JSONDecoder().decode(Netlist.self, from: #require(files["Netlist.json"]))
    #expect(nets.units == "mm" && nets.traceWidth == 0.45)
    #expect(nets.nets.map(\.name) == ["SIGNAL", "STATUS", "GND"])
    #expect(nets.nets.flatMap(\.pins) == ["J1.1", "R1.1", "R1.2", "D1.A", "D1.K", "J1.2"])
    #expect(nets.nets[1].route == [[31, 10], [43, 10], [43, 16.5]])
    #expect(files == Dictionary(uniqueKeysWithValues: board.exports.map { ($0.name, $0.data) }))
}
