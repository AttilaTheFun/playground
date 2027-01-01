import Foundation
import ShakerMedia
import Testing

extension EditorBrowserTests {
    @Test func spreadsheetRecalculatesAndReviewsExcelAndDelimitedText() throws {
        try withBrowserEditor { editor, work in
            let app = OfficeBrowser(editor: editor, work: work, owner: "spreadsheet", entry: "Workbook")
            let book = Spreadsheet(sheets: [
                Worksheet(name: "Print", cells: [
                    SheetCell("A1", .text("=1+2")), SheetCell("B1", .text("001")),
                    SheetCell("A2", .text("Poster, blue")), SheetCell("B2", .number(6)),
                    SheetCell("C2", .formula("=B2*Rates!A1")),
                ]),
                Worksheet(name: "Rates", cells: [SheetCell("A1", .number(7))]),
            ])
            let data = try book.xlsx()
            let file = work.appendingPathComponent("Print.xlsx")
            try data.write(to: file)
            try app.checkStarter()
            try app.checkFirstTap()
            try app.checkShortWindow()
            try app.checkMergedHeaders()
            try app.checkWorkbook(file, expected: book)
            #expect(try Data(contentsOf: file) == data)
            try app.checkDelimited()
            try app.checkTypedCells()
        }
    }
}

private extension OfficeBrowser {
    func cell(_ address: String, _ text: String) throws {
        try editor.wait("\(node("cell-" + address))?.innerText.trim() === \(try editor.literal(text))",
                        for: "\(address) showing \(text)")
    }

    func checkStarter() throws {
        try create("Spreadsheet", named: "Budget Lab")
        try cell("C5", "$58.00")
        try observeSaves()
        // The first grid frame can overlap the formula bar before the
        // toolbar is measured. Wait for the grid before aiming a single click.
        let quantity = node("cell-B2"), formula = node("formula")
        try editor.wait("""
            ((cell, field) => cell && field &&
                cell.getBoundingClientRect().top >= field.getBoundingClientRect().bottom
            )(\(quantity), \(formula))
            """, for: "B2 below the formula bar")
        let xy = try #require(try page.evaluate("""
            ((r) => [r.x + r.width / 2, r.y + r.height / 2])(\(quantity).getBoundingClientRect())
            """) as? [Double])
        try page.send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": xy[0], "y": xy[1]])
        try hit("cell-B2")
        try editor.wait("\(node("selection"))?.innerText.trim() === 'B2' && \(formula)?.value === '40'",
                        for: "the selected B2 quantity in the formula bar")
        let field = "document.activeElement"
        try editor.wait("\(field) === \(formula) && \(field).selectionStart === 0 && \(field).selectionEnd === 2",
                        for: "typing to replace the selected quantity")
        try page.send("Input.insertText", ["text": "9"])
        try editor.wait("\(field).value === '9'", for: "replacement instead of appending to 40")
        try hit("cancel")
        // Cancel removes its button, moves focus back to the grid and
        // restores the saved value. Wait for that frame before clicking.
        try editor.wait("""
            !\(node("cancel")) && \(formula)?.value === '40' && \(field) !== \(formula)
            """, for: "Cancel restoring the saved quantity and leaving the field")
        #expect(try page.evaluate("window.savedSources.length") as? Int == 0)
        try hit("formula")
        try editor.wait("\(field).value === '40'", for: "focused quantity")
        _ = try page.evaluate("\(field).select()")
        try page.send("Input.insertText", ["text": "60"])
        try editor.wait("\(field).value === '60'", for: "quantity draft")
        try hit("apply")
        try cell("C5", "$65.00")
        let changed = try Spreadsheet(swiftSource: saved(1))
        #expect(changed.sheets[0].cell(at: "B2")?.content == .number(60))
        #expect(changed.sheets[0].cell(at: "C5")?.input == "=SUM(C2:C4)")
        try undo()
        try cell("C5", "$58.00")
        #expect(try Spreadsheet(swiftSource: saved(2)) == Spreadsheet.starter)
    }

    func checkFirstTap() throws {
        // Touch browsers synthesize mouseenter before the tap. The first
        // tap selects without summoning the keyboard, the next starts input.
        try page.send("Emulation.setTouchEmulationEnabled", ["enabled": true])
        defer { _ = try? page.send("Emulation.setTouchEmulationEnabled", ["enabled": false]) }
        let button = node("cell-B4")
        let xy = try #require(try page.evaluate("""
            ((r) => [r.x + r.width / 2, r.y + r.height / 2])(\(button).getBoundingClientRect())
            """) as? [Double])
        for edit in [false, true] {
            try page.send("Input.dispatchTouchEvent", ["type": "touchStart", "touchPoints": [["x": xy[0], "y": xy[1]]]])
            try page.send("Input.dispatchTouchEvent", ["type": "touchEnd", "touchPoints": []])
            try editor.wait("\(node("selection"))?.innerText.trim() === 'B4'", for: "B4 tap")
            if edit {
                try editor.wait("\(node("formula")) === document.activeElement", for: "editing on second tap")
            } else {
                #expect(try page.evaluate("\(node("formula")) !== document.activeElement") as? Bool == true)
            }
        }
    }

    func checkShortWindow() throws {
        try files("xlsx")
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": 667, "height": 375, "deviceScaleFactor": 1, "mobile": false,
        ])
        // Keep the selected cell reachable alongside Files. After the
        // touch check that cell is B4 and the first row can be offscreen.
        try editor.wait("""
            ((cell, control) => {
                if (!cell || !control) return false;
                const box = cell.getBoundingClientRect(), panel = control.getBoundingClientRect();
                return panel.right <= 667 && panel.left > box.right &&
                    cell.contains(document.elementFromPoint(box.x + box.width/2, box.y + box.height/2));
            })(\(node("cell-B4")), \(node("import-xlsx")))
            """, for: "visible worksheet and Files in a short window")
        try page.send("Emulation.setDeviceMetricsOverride", [
            "width": 1280, "height": 800, "deviceScaleFactor": 1, "mobile": false,
        ])
        try editor.wait("\(node("import-xlsx"))?.getBoundingClientRect().left > 667",
                        for: "Files after resizing the worksheet")
    }

    func checkMergedHeaders() throws {
        let sheet = Worksheet(name: "Schedule", cells: [
            SheetCell("A1", .text("Year")), SheetCell("A2", .text("Team")), SheetCell("B2", .text("Start")),
            SheetCell("B3", .text("Morning")),
        ], mergedCells: ["A1:IV1", "A2:A1000"], frozenRows: 2, frozenColumns: 1)
        let file = work.appendingPathComponent("Schedule.xlsx")
        try Spreadsheet(sheets: [sheet]).xlsx().write(to: file)
        try choose(file)
        try cell("B3", "Morning")
        for (header, value, forward, back) in [("A1", "Year", "right", "left"), ("A2", "Team", "down", "up")] {
            try hit("cell-" + header)
            try hit("page-" + forward)
            try editor.wait("!\(node("cell-B3"))", for: "next page under the merged \(value) header")
            try cell("A1", "Year")
            try cell("A2", "Team")
            try hit("page-" + back)
            try cell("B3", "Morning")
        }
        try hit("import-cancel")
        try cell("C5", "$58.00")
    }

    func checkWorkbook(_ file: URL, expected: Spreadsheet) throws {
        try choose(file)
        try cell("C2", "42")
        try hit("import-cancel")
        try cell("C5", "$58.00")
        #expect(try page.evaluate("window.savedSources.length") as? Int == 2)
        try choose(file)
        try hit("import-replace")
        #expect(try Spreadsheet(swiftSource: saved(3)) == expected)
        try editor.wait(node("formula"), for: "formula bar after replacing the workbook")
        try cell("C2", "42")
        try undo()
        try cell("C5", "$58.00")
        #expect(try Spreadsheet(swiftSource: saved(4)) == Spreadsheet.starter)
        try redo()
        try cell("C2", "42")
        #expect(try Spreadsheet(swiftSource: saved(5)) == expected)
        try reopen()
        try cell("A1", "=1+2")
        try cell("B1", "001")
        try cell("C2", "42")
        try files("xlsx")
        #expect(try Spreadsheet.importingExcel(download("Workbook.xlsx")) == expected)
        #expect(try download("Sheet.csv") == Data("'=1+2,001,\r\n\"Poster, blue\",6,42\r\n".utf8))
        try hit("exact")
        try editor.wait("\(node("exact"))?.innerText.includes('Protect Text')", for: "trusted exact text")
        #expect(try download("Sheet.tsv") == Data("=1+2\t001\t\r\nPoster, blue\t6\t42\r\n".utf8))
    }

    func checkDelimited() throws {
        try observeSaves()
        for suffix in ["csv", "tsv"] {
            let bytes = Data((suffix == "csv" ? "=3+4,0007\r\n" : "=3+4\t0007\r\n12.25\t+44 20\t3.5\r\n").utf8)
            let file = work.appendingPathComponent("Labels." + suffix)
            try bytes.write(to: file)
            try choose(file)
            try cell("A1", "=3+4")
            try cell("B1", "0007")
            if suffix == "csv" {
                try hit("import-cancel")
                try cell("A1", "=1+2")
            } else {
                try hit("import-replace")
                let saved = try Spreadsheet(swiftSource: self.saved(1))
                #expect(saved.sheets[0].cell(at: "A1")?.content == .text("=3+4"))
                #expect(saved.sheets[0].cell(at: "B1")?.content == .text("0007"))
                try editor.wait(node("formula"), for: "formula bar after replacing with TSV")
                try cell("B1", "0007")
            }
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    func checkTypedCells() throws {
        try cell("A2", "12.25")
        try hit("range")
        try hit("cell-C2")
        try hit("convert")
        try editor.wait("\(node("converted"))?.innerText.includes('2 cells')", for: "two converted numbers")
        let converted = try Spreadsheet(swiftSource: saved(2))
        let data = converted.sheets[0]
        #expect(data.cell(at: "A1")?.content == .text("=3+4"))
        #expect(data.cell(at: "B1")?.content == .text("0007"))
        #expect(data.cell(at: "A2")?.content == .number(12.25))
        #expect(data.cell(at: "C2")?.content == .number(3.5))
        try undo()
        let original = try Spreadsheet(swiftSource: saved(3))
        #expect(original.sheets[0].cell(at: "A2")?.content == .text("12.25"))
        #expect(original.sheets[0].cell(at: "C2")?.content == .text("3.5"))
        try redo()
        #expect(try Spreadsheet(swiftSource: saved(4)) == converted)
        try hit("range")
        try hit("cell-A2")
        try hit("range")
        try hit("cell-B2")
        try hit("copy-range")
        try hit("range")
        try hit("cell-A3")
        try hit("paste")
        try hit("apply-paste")
        let pasted = try Spreadsheet(swiftSource: saved(5))
        #expect(pasted.sheets[0].cell(at: "A3")?.content == .number(12.25))
        #expect(pasted.sheets[0].cell(at: "B3")?.content == .text("+44 20"))
        try cell("B3", "+44 20")
        try hit("cell-A4")
        try hit("formula")
        try page.send("Input.insertText", ["text": "=SUM(A2:C3)"])
        try editor.wait(node("cancel"), for: "unapplied formula")
        try editor.click(#"[data-testid="close-editor"]"#)
        try editor.wait(node("finish-edit"), for: "decision before closing")
        try hit("apply")
        try cell("A4", "28")
        #expect(try Spreadsheet(swiftSource: saved(6)).sheets[0].cell(at: "A4")?.input == "=SUM(A2:C3)")
        try hit("cell-A5")
        try hit("formula")
        try page.send("Input.insertText", ["text": "=1+"])
        try editor.wait(node("cancel"), for: "incomplete formula")
        try hit("apply")
        _ = try saved(7)
        try files("xlsx")
        try editor.wait("\(node("excel-warning"))?.innerText.includes('Sheet1!A5')", for: "Excel formula notice")
        try hit("files")
        try hit("cell-A2")
        try editor.wait("document.activeElement === \(node("formula")) && document.activeElement.selectionEnd === 5",
                        for: "selected 12.25")
        for type in ["keyDown", "keyUp"] {
            try page.send("Input.dispatchKeyEvent", ["type": type, "key": "Delete", "code": "Delete",
                                                     "windowsVirtualKeyCode": 46])
        }
        let cleared = try Spreadsheet(swiftSource: saved(8))
        #expect(cleared.sheets[0].cell(at: "A2") == nil)
        try cell("A4", "15.75")
    }
}
