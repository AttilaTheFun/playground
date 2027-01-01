import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

extension LinuxMediaTests {
    /// Drive the installed editor. Check both copies in Downloads, the
    /// document on disk and the original, user-chosen PowerPoint file.
    func checkPresentation(_ ui: LinuxDesktop) throws {
        let project = ui.home.appendingPathComponent("slides.shaker")
        _ = try ProjectTemplate.deck.create(at: project)
        let source = project.appendingPathComponent("Sources/Slides/Presentation.swift")
        let original = try source.text()
        let incoming = Deck(width: 720, height: 540, slides: [
            Slide(background: 0x2B8060, elements: [
                SlideElement(kind: .text, x: 80, y: 40, width: 500, height: 90, text: "From the field"),
            ], notes: "Spoken, not printed."),
            Slide(background: 0xF5DD72),
        ])
        let input = ui.home.appendingPathComponent("deck.pptx")
        let saved = try incoming.pptx()
        try saved.write(to: input)

        try ui.open(project)
        try ui.click(365, ui.label("Presentation", 332...444, 412...439),
                     on: "Presentation", expecting: "the sun in Blue hour") {
            let sun = try ui.pixel(735, 445)
            return sun.red > 230 && (148...192).contains(sun.green) && sun.blue < 140
        }
        let edit = try ui.click(311, 493, on: "Slide title", shows: "Edit Text",
                                894...990, 252...282, action: true)
        let apply = try ui.click(932, edit, on: "Edit Text", shows: "Apply title",
                                 1056...1128, 420...462, action: true)
        ui.click(1042, apply - 155)
        try ui.type("s")
        #expect(try source.text() == original)
        let edited = original.replacingOccurrences(of: "Blue hour", with: "Blue hours")
        try ui.click(1092, apply, on: "Apply", expecting: "one complete title edit") { try source.text() == edited }
        let deck = try Deck(swiftSource: edited)

        let files = try ui.label("Import & Export", 896...1030, 181...216, action: true)
        let save = try ui.click(968, files, on: "Import & Export", shows: "Export PDF",
                                895...1002, 424...461, action: true)
        let pdf = ui.home.appendingPathComponent("Downloads/Presentation.pdf")
        let pptx = ui.home.appendingPathComponent("Downloads/Presentation.pptx")
        let pages = try deck.pdf()
        try ui.click(935, save, on: "Export PDF", expecting: "presentation PDF") { (try? Data(contentsOf: pdf)) == pages }
        let export = try ui.label("Export PowerPoint", 895...1044, 354...385, action: true)
        let expected = try deck.pptx()
        try ui.click(963, export, on: "Export PowerPoint", expecting: "editable PowerPoint") {
            (try? Data(contentsOf: pptx)) == expected
        }
        #expect(try Deck.importingPowerPoint(Data(contentsOf: pptx)).deck == deck)

        try ui.openOfficeFile(input, from: "Import PowerPoint", at: 958, 895...1056, 253...284)
        try ui.wait("review of the incoming slide") {
            let color = try ui.pixel(244, 341)
            return color.red < 60 && (115...140).contains(color.green)
        }
        #expect(try source.text() == edited)
        // The line spacing of the explanatory copy varies across SDL_ttf
        // versions. Anchor to the right edge of the filled Insert button.
        let insert = try ui.label("Insert After Slide", 1066...1070, 341...407, action: true)
        let replace = try ui.label("Replace All Slides", 895...1044, (insert + 27)...(insert + 51), action: true)
        let imported = try incoming.swiftSource()
        try ui.click(965, replace, on: "Replace All Slides", expecting: "replaced slides") { try source.text() == imported }
        ui.click(1022, 151)
        try ui.wait("undo import") { try source.text() == edited }
        ui.click(1097, 151)
        try ui.wait("redo import") { try source.text() == imported }
        #expect(try Data(contentsOf: input) == saved)
    }
}

extension LinuxDesktop {
    func openOfficeFile(_ file: URL, from button: String, at x: Int32,
                        _ xs: ClosedRange<Int32>, _ ys: ClosedRange<Int32>) throws {
        let row = try label(button, xs, ys, action: true)
        let title = try click(x, row, on: button, shows: "Open " + file.lastPathComponent, 316...508, 380...409)
        let field = title + 43
        click(420, field)
        try type(file.path)
        _ = try label("typed Office path", 337...506, (field - 11)...(field + 11))
        try click(831, label("Open", 810...864, 486...525, action: true), on: "Open " + file.lastPathComponent)
    }
}
