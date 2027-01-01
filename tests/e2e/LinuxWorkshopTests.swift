import Foundation
import ShakerWorkspace
import Testing

extension LinuxMediaTests {
    func checkDesignWorkshop(_ ui: LinuxDesktop) throws {
        let root = ui.home.appendingPathComponent(".local/share/shaker/Projects/bench.shaker")
        let platePath = "Sources/Designs/MountingPlate.swift"
        let boardPath = "Sources/Designs/SignalIndicator.swift"
        let plate = root.appendingPathComponent(platePath), board = root.appendingPathComponent(boardPath)
        var expected = try ProjectTemplate.workshop.files(named: "bench")
        let toolbar = try ui.pixel(228, 109)
        let workshop = try ui.click(268, 110, on: "New Project", shows: "Design Workshop", 316...484, 515...558)
        ui.click(366, 195)
        try ui.type("bench")
        try ui.click(390, workshop, on: "Design Workshop", shows: "template checkmark", 845...866, 515...578, action: true)
        try ui.click(831, 143, on: "Create", shows: "Refresh Files", 734...852, 313...359, action: true)
        try ui.wait("the new Design Workshop package") { FileManager.default.fileExists(atPath: board.path) }
        for (path, bytes) in expected {
            try #require(try Data(contentsOf: root.appendingPathComponent(path)) == bytes)
        }
        let plateSource = try plate.text(), boardSource = try board.text()
        let widened = plateSource.replacingOccurrences(of: "MountingPlate()", with: "MountingPlate(width: 160.0)")
        let moved = boardSource.replacingOccurrences(of: "IndicatorBoard()", with: "IndicatorBoard(r1X: 28, r1Y: 7)")

        // Check both the drawing and the saved file. A changed label alone
        // cannot account for the plate surface or R1 moving to these points.
        func plateVisible(_ wide: Bool) throws -> Bool {
            let centre = try ui.pixel(410, 457), edge = try ui.pixel(190, 320)
            return centre.red < 90 && centre.green > 160 && (wide ? edge.green > 160 : edge.green < 60)
        }
        func boardVisible(_ shifted: Bool) throws -> Bool {
            let start = try ui.pixel(402, 386), end = try ui.pixel(432, 344)
            return shifted ? start.red < 60 && end.red > 205 : start.red > 205 && end.red < 60
        }
        try ui.click(390, ui.label("Mounting Plate", 332...450, 412...445),
                     on: "Mounting Plate", expecting: "the initial plate") { try plateVisible(false) }
        ui.click(1070, 237) // Width in millimetres
        try ui.press("Control_L", "a")
        // This field recalculates the drawing and validates the draft on
        // every key. Observe each change before typing the following digit.
        for digit in ["1", "6", "0"] {
            try ui.type(digit)
            try ui.settled("width field")
        }
        try #require(try plate.text() == plateSource)
        try ui.press("Return")
        try ui.wait("the committed 160 mm plate") { try plateVisible(true) && plate.text() == widened }
        ui.click(1024, 152) // Undo
        try ui.wait("the original plate") { try plateVisible(false) && plate.text() == plateSource }
        ui.click(1097, 152) // Redo
        try ui.wait("the widened plate") { try plateVisible(true) && plate.text() == widened }
        try checkExport("Part", files: ["MountingPlate.dxf", "MountingPlate.stl"], from: platePath, in: root, on: ui)

        try ui.backToProject()
        try ui.click(393, ui.label("Signal Indicator", 332...450, 472...509),
                     on: "Signal Indicator", expecting: "the initial PCB") { try boardVisible(false) }
        ui.drag(423, 385, to: 451, 343) // R1 from (26, 10) to (28, 7) mm
        try ui.wait("the moved resistor") { try boardVisible(true) && board.text() == moved }
        ui.click(1024, 152)
        try ui.wait("one Undo restoring both coordinates") { try boardVisible(false) && board.text() == boardSource }
        ui.click(1097, 152)
        try ui.wait("the restored drag") { try boardVisible(true) && board.text() == moved }
        try checkExport("Circuit", files: ["Board.svg", "Netlist.json", "Parts.csv"], from: boardPath, in: root, on: ui)
        try ui.backToProject()
        try ui.click(343, 142, on: "Close", expecting: "the project toolbar to be undimmed") {
            try ui.pixel(228, 109) == toolbar
        }

        // The desktop editors export design files. Round-trip the complete
        // Swift project separately using the same package ZIP APIs as Shaker.
        let package = try #require(try SwiftPackageFolder(opening: root))
        let files = try ProjectBundle.files(in: ProjectExport.sourceZIP(package))
        expected[platePath] = Data(widened.utf8)
        expected[boardPath] = Data(moved.utf8)
        try #require(files == expected)
        let copy = try ProjectBundle.create(at: ui.home.appendingPathComponent("copy.shaker"), files: files)
        try ui.open(copy)
        try ui.click(390, ui.label("Exported Mounting Plate", 332...450, 412...445),
                     on: "Exported Mounting Plate", expecting: "the exported plate") { try plateVisible(true) }
        try ui.backToProject()
        try ui.click(393, ui.label("Exported Signal Indicator", 332...450, 472...509),
                     on: "Exported Signal Indicator", expecting: "the exported PCB") { try boardVisible(true) }
        print("Created a Workshop, saved both edits, verified Undo and Redo, exported five files and reopened the Swift project.")
    }
}

/// Exercise actual downloads from the desktop editor. Resolve the expected
/// design from saved Swift, independently of any draft displayed in the UI.
private func checkExport(_ name: String, files: Set<String>, from source: String,
                         in root: URL, on ui: LinuxDesktop) throws {
    let downloads = ui.home.appendingPathComponent("Downloads")
    func archives() -> [URL] {
        let urls = try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil)
        return (urls ?? []).filter { $0.lastPathComponent.hasPrefix(name + "-") && $0.pathExtension == "zip" }
    }
    let previous = Set(archives())
    try ui.click(1041, 789, on: "Export \(name)", expecting: "a new \(name) ZIP") {
        archives().count > previous.count
    }
    let output = try #require(Set(archives()).subtracting(previous).first)
    let package = try #require(try SwiftPackageFolder(opening: root, includingResources: true))
    let content = try ProjectContent.read(package)
    let item = try #require(content.documents.first { $0.primary.path == source }?.primary)
    let design = try #require(content.design(item))
    #expect(Set(design.model.exports.map(\.name)) == files)
    #expect(try Data(contentsOf: output) == design.archive())
}
