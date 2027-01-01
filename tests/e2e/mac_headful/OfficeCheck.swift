import AppKit
import Foundation
import IsomerHeadless
import ShakerMedia
import ShakerWorkspace
import XCTest

/// Open content-only packages through the test host's document commands.
/// All changes after creation go through the editor's own controls.
@MainActor struct OfficeCheck {
    private enum Failure: Error {
        case wrongWindow(String), missingFocus(String), didNotSave(String, String), missingParagraph
    }

    private let app: HeadlessApp
    private let file: URL
    private let original: Data
    private let window: NSWindow

    private init(_ app: HeadlessApp, template: ProjectTemplate, package: String, path: String,
                 editor: String, control: String, open: () throws -> Void) async throws {
        self.app = app
        let runner = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let project = try template.create(at: runner.appendingPathComponent(package, isDirectory: true))
        file = project.appendingPathComponent(path)
        original = try Data(contentsOf: file)
        try open()
        let card = "open-document-\(path.utf8.count):\(path):Shaker.\(editor):media"
        try await app.visible(card)
        try await app.click(card)
        let controls = try await app.visible(control)
        let title = file.deletingPathExtension().lastPathComponent
        guard let active = NSApp.keyWindow, active.title == title else { throw Failure.wrongWindow(title) }
        window = active
        XCTAssertNil(controls.element("Show Source"))
    }

    /// Distinguish an unattached field from a mounted one that lost focus.
    /// Include the responder's type and comparisons only, never its text.
    private func focusReport(_ expected: String) -> String {
        let responder = window.firstResponder
        let kind = responder.map { String(describing: type(of: $0)) } ?? "none"
        let input = responder as? NSTextView
        func containsField(_ view: NSView) -> Bool {
            guard !view.isHidden else { return false }
            if let field = view as? NSTextView, field.isEditable, field.string == expected { return true }
            return view.subviews.contains { containsField($0) }
        }
        let mounted = window.contentView.map { containsField($0) } ?? false
        return "key=\(window.isKeyWindow) responder=\(kind) editable=\(input?.isEditable == true) "
            + "textMatches=\(input?.string == expected) mountedWithExpectedText=\(mounted)"
    }

    /// Exercise the actual focused TextEditor or TextField, including its
    /// SwiftUI binding. Never type into another window or use the clipboard.
    private func replace(_ text: String, with replacement: String) async throws {
        let start = ContinuousClock.now
        let deadline = start + .seconds(12)
        var reported = false
        repeat {
            if !reported, ContinuousClock.now >= start + .seconds(6) {
                print("Editor focus after six seconds, \(focusReport(text))")
                reported = true
            }
            if window.isKeyWindow, let input = window.firstResponder as? NSTextView,
               input.isEditable, input.string == text {
                input.insertText(replacement, replacementRange: NSRange(location: 0, length: text.utf16.count))
                return
            }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        throw Failure.missingFocus(focusReport(text))
    }

    private func save(_ action: String, expecting data: Data) async throws {
        try await app.click(action)
        let deadline = ContinuousClock.now + .seconds(12)
        while try Data(contentsOf: file) != data {
            guard ContinuousClock.now < deadline else { throw Failure.didNotSave(window.title, action) }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    private func checkHistory(_ updated: Data, files: String, buttons: [String]) async throws {
        // The file controls should be available without presenting a picker
        // or adding a history entry between the edit and Undo.
        try await app.click(files)
        let panel = try await app.visible(buttons[0])
        for label in buttons {
            let button = try XCTUnwrap(panel.element(label), label)
            XCTAssertEqual(button.role, "button", label)
            XCTAssertFalse(button.disabled, label)
        }
        XCTAssertEqual(try Data(contentsOf: file), updated)
        try await save("Undo", expecting: original)
        try await save("Redo", expecting: updated)
    }

    static func document(_ app: HeadlessApp, open: () throws -> Void) async throws {
        let check = try await OfficeCheck(app, template: .document, package: "Notes.shaker",
            path: "Sources/Writing/Letter.swift", editor: "DocumentEditor", control: "document-write-on-page", open: open)
        defer { check.window.close() }
        var model = try ShakerMedia.Document(swiftSource: String(decoding: check.original, as: UTF8.self))
        XCTAssertEqual(model, .starter)
        guard case .paragraph(var heading) = model.blocks.first, heading.runs.count == 1 else {
            throw Failure.missingParagraph
        }
        let text = "GARDEN NOTES"
        try await app.click("document-write-on-page")
        try await app.visible("document-apply")
        try await check.replace(heading.text, with: text)
        try await app.visible(text)
        XCTAssertEqual(try Data(contentsOf: check.file), check.original)
        heading.runs[0].text = text
        model.blocks[0] = .paragraph(heading)
        let updated = Data(try model.swiftSource().utf8)
        try await check.save("document-apply", expecting: updated)
        try await app.visible("document-write-on-page")
        try await check.checkHistory(updated, files: "document-files",
                                     buttons: ["Import Word…", "Export Word", "Export PDF"])
        print("Document on-page edit, saved Swift, Word and PDF controls, Undo and Redo passed.")
    }

    static func spreadsheet(_ app: HeadlessApp, open: () throws -> Void) async throws {
        let check = try await OfficeCheck(app, template: .spreadsheet, package: "Budget.shaker",
            path: "Sources/Sheets/Workbook.swift", editor: "SpreadsheetEditor", control: "spreadsheet-cell-B2", open: open)
        defer { check.window.close() }
        let model = try Spreadsheet(swiftSource: String(decoding: check.original, as: UTF8.self))
        XCTAssertEqual(model, .starter)
        var quantity = try XCTUnwrap(model.sheets.first?.cell(at: "B2"))
        XCTAssertEqual(try model.calculated().value(sheet: 0, address: "C5"), .number(58))

        // First click selects B2, second focuses its value in the formula bar.
        try await app.click("spreadsheet-cell-B2")
        try await app.click("spreadsheet-cell-B2")
        try await check.replace(quantity.input, with: "60")
        let draft = try await app.visible("spreadsheet-cancel")
        XCTAssertEqual(draft.element("spreadsheet-formula")?.value, "60")
        XCTAssertEqual(try Data(contentsOf: check.file), check.original)
        quantity.content = .number(60)
        let updated = Data(try model.setting(quantity, in: 0).swiftSource().utf8)
        try await check.save("spreadsheet-apply", expecting: updated)
        try await app.visible("spreadsheet-cell-C5")
        try await app.click("spreadsheet-cell-C5")
        let formula = try await app.visible("=SUM(C2:C4)")
        XCTAssertEqual(formula.element("spreadsheet-formula")?.value, "=SUM(C2:C4)")
        let saved = try Spreadsheet(swiftSource: String(contentsOf: check.file, encoding: .utf8))
        XCTAssertEqual(try saved.calculated().value(sheet: 0, address: "C5"), .number(65))
        try await check.checkHistory(updated, files: "spreadsheet-files", buttons: [
            // Excel export appears once the formula review has completed.
            "Export Excel", "Import Excel…", "Import CSV…", "Import TSV…", "Export CSV", "Export TSV",
        ])
        print("Spreadsheet formula bar, B2 edit, saved C5 total, Excel, CSV and TSV controls, Undo and Redo passed.")
    }
}
