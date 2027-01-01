import AppKit
import Foundation
import IsomerHeadless
import ShakerMedia
import ShakerWorkspace
import XCTest

/// Exercise the content-only template. The editor is the only writer after
/// creation. Never present an open or save panel in this unattended test.
@MainActor enum DeckCheck {
    private enum Failure: Error { case wrongWindow, didNotSave(String) }

    static func exercise(_ app: HeadlessApp, open: () throws -> Void) async throws {
        let runner = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let project = try ProjectTemplate.deck.create(at: runner.appendingPathComponent("Talk.shaker", isDirectory: true))
        let path = "Sources/Slides/Presentation.swift"
        let file = project.appendingPathComponent(path)
        let original = try Data(contentsOf: file)
        let starter = try Deck(swiftSource: String(decoding: original, as: UTF8.self))
        XCTAssertEqual(starter, .starter)
        let second = try XCTUnwrap(starter.slides.dropFirst().first)
        var edited = starter
        edited.slides.insert(second, at: 2)
        let updated = Data(try edited.swiftSource().utf8)

        func saved(_ expected: Data, after action: String) async throws {
            let deadline = ContinuousClock.now + .seconds(12)
            while try Data(contentsOf: file) != expected {
                guard ContinuousClock.now < deadline else { throw Failure.didNotSave(action) }
                try await Task.sleep(for: .milliseconds(80))
            }
        }

        try open()
        let card = "open-document-\(path.utf8.count):\(path):Shaker.DeckEditor:media"
        try await app.visible(card)
        try await app.click(card)
        let controls = try await app.visible("deck-duplicate-slide")
        guard let window = NSApp.keyWindow, window.title == "Presentation" else { throw Failure.wrongWindow }
        defer { window.close() }
        XCTAssertNil(controls.element("Show Source"))

        try await app.click("deck-slide-2")
        try await app.visible("Slide 2 of \(starter.slides.count)")
        try await app.click("deck-duplicate-slide")
        try await saved(updated, after: "Duplicate")
        try await app.visible("Slide 3 of \(edited.slides.count)")

        try await app.click("deck-insert")
        try await app.visible("deck-import-image")
        try await app.click("deck-done")
        try await app.click("deck-files")
        for name in ["deck-import-pptx", "deck-export-pptx", "deck-export-pdf"] {
            let panel = try await app.visible(name)
            XCTAssertEqual(panel.element(name)?.disabled, false)
        }
        try await app.click("deck-done")

        try await app.click("deck-slide-1")
        try await app.visible("Slide 1 of \(edited.slides.count)")
        try await app.click("deck-present")
        try await app.visible("1 / \(edited.slides.count)")
        try await app.click("deck-next")
        try await app.visible("2 / \(edited.slides.count)")
        try await app.click("deck-back")
        try await app.visible("1 / \(edited.slides.count)")
        try await app.click("deck-end")
        try await app.visible("deck-present")
        XCTAssertEqual(try Data(contentsOf: file), updated)

        // Presentation and inspector navigation must not add history entries.
        try await app.click("Undo")
        try await saved(original, after: "Undo")
        try await app.visible("Slide 1 of \(starter.slides.count)")
        try await app.click("Redo")
        try await saved(updated, after: "Redo")
        try await app.visible("Slide 1 of \(edited.slides.count)")
        print("Deck window, slide duplication, file controls, presentation, saved Swift, Undo and Redo passed.")
    }
}
