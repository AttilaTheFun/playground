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
        case wrongCell(String)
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
    private func focusReport(_ expected: String, selection: NSRange?, step: String) -> String {
        let responder = window.firstResponder
        let kind = responder.map { String(describing: type(of: $0)) } ?? "none"
        let input = responder as? NSTextView
        func containsField(_ view: NSView) -> Bool {
            guard !view.isHidden else { return false }
            if let field = view as? NSTextField, field.isEditable, field.stringValue == expected { return true }
            if let field = view as? NSTextView, field.isEditable, field.string == expected { return true }
            return view.subviews.contains { containsField($0) }
        }
        let mounted = window.contentView.map { containsField($0) } ?? false
        let requested = selection.map(NSStringFromRange) ?? "any"
        let actual = input.map { NSStringFromRange($0.selectedRange()) } ?? "none"
        return "step=\(step) key=\(window.isKeyWindow) responder=\(kind) editable=\(input?.isEditable == true) "
            + "textMatches=\(input?.string == expected) mountedWithExpectedText=\(mounted) "
            + "requestedRange=\(requested) observedRange=\(actual)"
    }

    /// Exercise the actual focused TextEditor or TextField, including its
    /// SwiftUI binding. Never type into another window or use the clipboard.
    private func replace(_ text: String, with replacement: String, step: String) async throws {
        let input = try await focusedInput(text, step: step)
        input.insertText(replacement, replacementRange: NSRange(location: 0, length: text.utf16.count))
    }

    private func focusedInput(_ text: String, selection: NSRange? = nil, step: String) async throws -> NSTextView {
        let start = ContinuousClock.now
        let deadline = start + .seconds(12)
        var reported = false
        repeat {
            if !reported, ContinuousClock.now >= start + .seconds(6) {
                print("Editor focus after six seconds, \(focusReport(text, selection: selection, step: step))")
                reported = true
            }
            if window.isKeyWindow, let input = window.firstResponder as? NSTextView,
               input.isEditable, input.string == text, selection == nil || input.selectedRange() == selection {
                return input
            }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        throw Failure.missingFocus(focusReport(text, selection: selection, step: step))
    }

    /// Read B2's live frame from this app's accessibility tree. Send the two
    /// down/up pairs to this window only, through AppKit's own event queue.
    private func doubleClick(_ id: String) async throws {
        let app = self.app
        let frame = try await Task.detached { try app.inspect(id).params["frame"] }.value
        let box = (frame ?? "").split(separator: " ").compactMap { Double($0) }
        guard box.count == 4, box[2] > 0, box[3] > 0, let main = NSScreen.screens.first,
              window.isKeyWindow else { throw Failure.wrongWindow(id) }
        let point = NSPoint(x: box[0] + box[2] / 2, y: main.frame.maxY - (box[1] + box[3] / 2))
        guard window.frame.contains(point) else { throw Failure.wrongWindow(id) }
        let location = window.convertPoint(fromScreen: point)
        for click in 1...2 {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: click, pressure: kind == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    private func selected(_ address: String, value: String) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            let controls = try await app.readControls()
            let selection = controls.element("spreadsheet-selection")
            let formula = controls.element("spreadsheet-formula")
            if selection?.label.contains(address) == true, formula?.value == value { return }
            try await Task.sleep(for: .milliseconds(60))
        } while ContinuousClock.now < deadline
        throw Failure.wrongCell(address)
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
        try await check.replace(heading.text, with: text, step: "document heading")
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
        try await check.doubleClick("spreadsheet-cell-B2")
        try await check.selected("B2", value: quantity.input)
        _ = try await check.focusedInput(quantity.input, step: "B2 double click")
        let start = try await app.readControls()
        XCTAssertNil(start.element("spreadsheet-cancel"), "Focusing the current value must not create a draft")
        try await check.replace(quantity.input, with: "60", step: "B2 before replacement")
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
        // Start in the grid. Send keys through the responder chain without
        // clicking again or selecting the formula text on behalf of the app.
        try await app.click("spreadsheet-files")
        try await app.click("spreadsheet-cell-B2")
        try await check.selected("B2", value: "60")
        XCTAssertFalse(check.window.firstResponder is NSTextView)
        try KeyboardCheck.press(.four, in: check.window)
        _ = try await check.focusedInput("4", selection: NSRange(location: 1, length: 0), step: "B2 first key")
        try KeyboardCheck.press(.five, in: check.window)
        _ = try await check.focusedInput("45", selection: NSRange(location: 2, length: 0), step: "B2 second key")
        // The initial placement must not fight a subsequent native cursor move.
        try KeyboardCheck.press(.left, in: check.window)
        _ = try await check.focusedInput("45", selection: NSRange(location: 1, length: 0), step: "B2 left")
        try KeyboardCheck.press(.right, in: check.window)
        _ = try await check.focusedInput("45", selection: NSRange(location: 2, length: 0), step: "B2 right")
        try KeyboardCheck.press(.enter, in: check.window)
        try await check.selected("B3", value: "3")
        _ = try await check.focusedInput("3", selection: NSRange(location: 0, length: 1), step: "B3 after Return")
        try KeyboardCheck.press(.seven, in: check.window)
        _ = try await check.focusedInput("7", step: "B3 typed replacement")
        try KeyboardCheck.press(.tab, in: check.window)
        try await check.selected("C3", value: "=B3*Prices!B3")
        let expression = "=B3*Prices!B3"
        _ = try await check.focusedInput(expression, selection: NSRange(location: 0, length: expression.utf16.count),
                                         step: "C3 after Tab")
        try KeyboardCheck.press(.five, in: check.window)
        _ = try await check.focusedInput("5", step: "C3 typed replacement")

        var expected = saved
        for (address, number) in [("B2", 45.0), ("B3", 7.0), ("C3", 5.0)] {
            var cell = try XCTUnwrap(expected.sheets[0].cell(at: address))
            cell.content = .number(number)
            expected = try expected.setting(cell, in: 0)
        }
        try await check.save("spreadsheet-apply", expecting: Data(try expected.swiftSource().utf8))
        let result = try Spreadsheet(swiftSource: String(contentsOf: check.file, encoding: .utf8))
        XCTAssertEqual(result.sheets[0].cell(at: "B2")?.content, .number(45))
        XCTAssertEqual(result.sheets[0].cell(at: "B3")?.content, .number(7))
        XCTAssertEqual(result.sheets[0].cell(at: "C3")?.content, .number(5))
        print("Spreadsheet grid, formula bar, Return, Tab, three saved cells, export controls and history passed.")
    }
}
