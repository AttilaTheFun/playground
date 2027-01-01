import Foundation
import ShakerMedia
import Testing

extension OfficeBrowserTests {
    @Test func presentationEditsPersistAndPresentationControlsLeaveHistoryAlone() throws {
        try withBrowserEditor { editor, work in
            let app = OfficeBrowser(editor: editor, work: work, owner: "deck", entry: "Presentation")
            try app.checkSlides()
        }
    }
}

private extension OfficeBrowser {
    func checkSlides() throws {
        try create("Slide Deck", named: "Slide Lab")
        try observeSaves()
        try hit("slide-2")
        try editor.wait("\(node("canvas"))?.innerText.includes('Watch the light')", for: "second slide")
        try hit("duplicate-slide")
        let expected = try Deck.starter.applying(.duplicateSlide, at: .init(slide: 1)).deck
        #expect(try Deck(swiftSource: saved(1)) == expected)
        try editor.wait(node("slide-4"), for: "duplicate slide")
        try hit("slide-1")
        try editor.wait("\(node("canvas"))?.innerText.includes('Blue hour')", for: "first slide")
        try hit("present")
        try hit("next")
        try editor.wait("\(node("projection"))?.innerText.includes('Watch the light')", for: "second slide in presentation")
        #expect(try page.evaluate("document.body.innerText.includes('Compare a warm streetlamp')") as? Bool == false)
        try hit("end")
        try undo()
        #expect(try Deck(swiftSource: saved(2)) == .starter)
        try redo()
        #expect(try Deck(swiftSource: saved(3)) == expected)
        try reopen()
        try editor.wait("\(node("slide-4")) && \(node("canvas"))?.innerText.includes('Blue hour')",
                        for: "slides persisted")
    }
}
