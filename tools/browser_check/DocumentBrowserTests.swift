import Foundation
import ShakerMedia
import Testing

extension EditorBrowserTests {
    @Test func documentReviewsWordAndPersistsEditablePagesAndPDF() throws {
        try withBrowserEditor { editor, work in
            let app = OfficeBrowser(editor: editor, work: work, owner: "document", entry: "Letter")
            let fixture = Document(blocks: [
                .paragraph(.init("Lighthouse", kind: .title)),
                .paragraph(.init([TextRun("Walk to the "), TextRun("coast", bold: true)])),
                .table(.init([[.init("Stop"), .init("Time")], [.init("Pier"), .init("08:00")]])),
            ], footer: "Field trip", pageNumbers: true)
            let file = work.appendingPathComponent("Trip.docx")
            let data = try fixture.docx()
            try data.write(to: file)
            try app.checkLetter(file, expected: Document.importingWord(data).document)
            #expect(try Data(contentsOf: file) == data)
        }
    }
}

private extension OfficeBrowser {
    func checkLetter(_ file: URL, expected: Document) throws {
        func preview(_ word: String) throws {
            try editor.wait("\(node("preview"))?.innerText.includes('\(word)')", for: "page containing \(word)")
        }
        try create("Document", named: "Notes Lab")
        try preview("garden")
        try observeSaves()
        // Opening the inline editor is the focus request. No extra click
        // inside the page or the old inspector should be needed to type.
        try hit("write-on-page")
        try editor.wait("""
            document.activeElement?.tagName === "TEXTAREA" &&
            \(node("inline-input"))?.contains(document.activeElement)
            """, for: "the new on-page field to own keyboard focus")
        try page.send("Input.insertText", ["text": "Draft"])
        try editor.wait("document.activeElement?.value?.includes('Draft')", for: "typing in the page")
        try hit("cancel")
        try editor.wait(node("write-on-page"), for: "the inspector after cancelling a draft")
        #expect(try page.evaluate("window.savedSources.length") as? Int == 0)
        try choose(file)
        try preview("Lighthouse")
        try hit("import-cancel")
        try preview("garden")
        #expect(try page.evaluate("window.savedSources.length") as? Int == 0)

        try choose(file)
        try hit("import-replace")
        #expect(try Document(swiftSource: saved(1)) == expected)
        try undo()
        try preview("garden")
        #expect(try Document(swiftSource: saved(2)) == Document.starter)
        try redo()
        try preview("Lighthouse")
        #expect(try Document(swiftSource: saved(3)) == expected)
        try reopen()
        try preview("Lighthouse")
        try files("docx")
        let word = try download("Document.docx")
        #expect(try Document.importingWord(word).document == expected)
        #expect(try download("Document.pdf") == expected.pdf())
    }
}
