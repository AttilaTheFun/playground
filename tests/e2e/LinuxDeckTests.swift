import Foundation
import ShakerMedia
import ShakerWorkspace
import Testing

extension LinuxMediaTests {
    func checkPresentation(_ ui: LinuxDesktop) throws {
        let project = ui.home.appendingPathComponent("slides.shaker")
        _ = try ProjectTemplate.deck.create(at: project)
        let source = project.appendingPathComponent("Sources/Slides/Presentation.swift")
        let original = try source.text()

        try ui.open(project)
        ui.click(365, try ui.label("Presentation", 332...444, 412...439))
        try ui.wait("the sun in Blue hour") {
            let sun = try ui.pixel(735, 445)
            return sun.red > 230 && (148...192).contains(sun.green) && sun.blue < 140
        }
        ui.click(311, 493) // Slide text, not the list of layers.
        ui.click(932, try ui.label("Edit Text", 894...990, 252...282, action: true))
        _ = try ui.label("Apply title", 1056...1128, 420...462, action: true)
        ui.click(1042, 285)
        try ui.type("s")
        #expect(try source.text() == original)
        ui.click(1092, 440)
        let edited = original.replacingOccurrences(of: "Blue hour", with: "Blue hours")
        try ui.wait("one complete title edit") { try source.text() == edited }
        #expect(try Deck(swiftSource: edited).slides[0].elements.contains { $0.text == "Blue hours" })
        ui.click(1022, 151)
        try ui.wait("undo title") { try source.text() == original }
        ui.click(1097, 151)
        try ui.wait("redo title") { try source.text() == edited }
    }
}
