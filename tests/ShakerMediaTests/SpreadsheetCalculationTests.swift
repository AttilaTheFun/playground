import ShakerMedia
import Testing

private func calculated(_ cells: [SheetCell]) throws -> Spreadsheet.Calculation {
    try Spreadsheet(sheets: [Worksheet(name: "Main", cells: cells)]).calculated()
}

@Test func spreadsheetRecalculatesAcrossSheetsAndRenames() throws {
    let original = Spreadsheet.starter
    let before = try original.calculated()
    #expect(before.warnings.isEmpty)
    #expect(before.value(sheet: 0, address: "C5") == .number(58))
    let edited = try original.setting(SheetCell("B2", .number(1.5)), in: 1)
        .renaming(sheet: 1, to: "Pat's prices")
    let after = try edited.calculated()
    #expect(after.value(sheet: 0, address: "c5") == .number(104))
    #expect(after.cell(sheet: 0, address: "C2")?.input == "=B2*'Pat''s prices'!B2")
    #expect(before.value(sheet: 0, address: "C5") == .number(58))
    #expect(before.value(sheet: 0, address: "D1") == .blank)
    #expect(before.value(sheet: 99, address: "A1") == .error("#REF!"))
}

@Test func spreadsheetAggregatesAndLazyConditions() throws {
    let report = Worksheet(name: "Results", cells: [
        SheetCell("A1", .formula("=SUM('Data 1'!$A$1:B3, 4)", cached: .number(999))),
        SheetCell("A2", .formula("=average('Data 1'!B3:A1)")),
        SheetCell("A3", .formula("=COUNT('Data 1'!A1:B3)")),
        SheetCell("A4", .formula("=min('Data 1'!A1:B3)")),
        SheetCell("A5", .formula("=MAX('Data 1'!A1:B3)")),
        SheetCell("A6", .formula("=IF(A1>=16, \"OK\", A6)")),
        SheetCell("A7", .formula("=IF(FALSE, 1/0, IF(A6=\"ok\", 2^3 + (6-2)*50%, 0))")),
        SheetCell("A8", .formula("=A6 & \" \" & (1.0E2 + 5)")),
        SheetCell("A9", .formula("=IF(2<>2,TRUE)")),
        SheetCell("A10", .formula("=-2^2+3*2")),
    ])
    let values = Worksheet(name: "Data 1", cells: [
        SheetCell("A1", .number(9)), SheetCell("A2", .number(3)),
        SheetCell("B1", .boolean(true)), SheetCell("B2", .text("98")),
    ])
    let result = try Spreadsheet(sheets: [report, values]).calculated()
    let expected: [SheetValue] = [
        .number(16), .number(6), .number(2), .number(3), .number(9),
        .text("OK"), .number(10), .text("OK 105"), .boolean(false), .number(10),
    ]
    #expect(result.warnings.isEmpty)
    for (i, value) in expected.enumerated() {
        #expect(result.value(sheet: 0, address: "A\(i + 1)") == value)
    }
}

@Test func spreadsheetRetainsUnknownExpressionsAndFlagsStaleResults() throws {
    let custom = SheetCell("A1", .formula("=FUTURE(A2)", cached: .number(77)))
    let grid = try calculated([
        custom, SheetCell("A2", .number(10)), SheetCell("B1", .formula("=A1+1")),
        SheetCell("C1", .formula("=FUTURE(7)")),
        SheetCell("D1", .formula("=B1", cached: .text("Previously"))),
        SheetCell("E1", .formula("=[Other]Costs!A1", cached: .number(11))),
    ])
    #expect(grid.cell(sheet: 0, address: "A1") == custom)
    #expect(grid.value(sheet: 0, address: "A1") == .number(77))
    #expect(grid.warning(sheet: 0, address: "A1")?.contains("saved value") == true)
    #expect(grid.value(sheet: 0, address: "B1") == .error("#N/A"))
    #expect(grid.value(sheet: 0, address: "C1") == .error("#NAME?"))
    #expect(grid.value(sheet: 0, address: "D1") == .text("Previously"))
    #expect(grid.value(sheet: 0, address: "E1") == .number(11))
    #expect(grid.warnings.count == 5)
}

@Test func spreadsheetCyclesIdentifyNamesAndDoNotPoisonOtherCells() throws {
    let grid = try Spreadsheet(sheets: [
        Worksheet(name: "Alpha", cells: [
            SheetCell("A1", .formula("=Beta!B3")), SheetCell("A2", .formula("=C2")),
            SheetCell("A3", .formula("=IF(1=1,42,A1)")),
        ]),
        Worksheet(name: "Beta", cells: [SheetCell("B3", .formula("=SUM(Alpha!A1:B1)"))]),
    ]).calculated()
    #expect(grid.warning(sheet: 0, address: "A1")?.contains("Alpha!A1 → Beta!B3 → Alpha!A1") == true)
    #expect(grid.value(sheet: 1, address: "B3") == .error("#CYCLE!"))
    #expect(grid.value(sheet: 0, address: "A2") == .number(0))
    #expect(grid.value(sheet: 0, address: "A3") == .number(42))
}

@Test func spreadsheetRefusesRunawayFormulasAndReportsInvalidInputs() throws {
    let nested = "=" + String(repeating: "(", count: 1024) + "1" + String(repeating: ")", count: 1024)
    let malformed = [
        ("=1/0", "#DIV/0!"), ("=AVERAGE(D1:D2)", "#DIV/0!"), ("=10^400", "#NUM!"),
        ("=Missing!A1", "#REF!"), ("=XFD1", "#REF!"), ("=SUM(A1:IV10000)", "#LIMIT!"),
        ("=IF(2)", "#VALUE!"), ("=SUM(\"oops\")", "#VALUE!"), (nested, "#LIMIT!"),
        ("=" + String(repeating: "1+", count: 1000) + "0", "#LIMIT!"),
    ]
    let grid = try calculated(malformed.enumerated().map { SheetCell("A\($0.offset + 1)", .formula($0.element.0)) })
    for (i, pair) in malformed.enumerated() {
        #expect(grid.value(sheet: 0, address: "A\(i + 1)") == .error(pair.1))
    }
    #expect(throws: SpreadsheetFailure.calculationLimit) {
        try calculated((1...6).map { SheetCell("A\($0)", .formula("=SUM(B1:K10000)")) })
    }
}

@Test func spreadsheetCancellationStopsCalculation() async {
    let task = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try Spreadsheet.starter.calculated()
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func spreadsheetBoundedDependencyPathAndBlankComparison() throws {
    let chain = (1...150).map { SheetCell("A\($0)", .formula("=SUM(A\($0 + 1):A\($0 + 1))")) }
    let result = try calculated(chain + [
        SheetCell("B1", .formula("=IF(C1=\"\",10,20)")),
        SheetCell("B2", .formula("=IF(C1=0,30,40)")),
    ])
    #expect(result.value(sheet: 0, address: "A1") == .error("#LIMIT!"))
    #expect(result.value(sheet: 0, address: "A129") == .number(0))
    #expect(result.value(sheet: 0, address: "B1") == .number(10))
    #expect(result.value(sheet: 0, address: "B2") == .number(30))
}

@Test func spreadsheetDashboardCanAggregateLaterFormulaRows() throws {
    let summary = Worksheet(name: "Overview", cells: [SheetCell("B1", .formula("=SUM(Values!B1:B1200)"))])
    let values = Worksheet(name: "Values", cells: (1...1200).map { SheetCell("B\($0)", .formula("=1+1")) })
    let dashboard = try Spreadsheet(sheets: [summary, values]).calculated()
    #expect(dashboard.value(sheet: 0, address: "B1") == .number(2400))
}

@Test func spreadsheetBrokenReferencesNeverUseAnOldNumber() throws {
    let broken = [
        "=#REF!", "=SUM(#REF!,1)", "=Missing!A1", "=A0", "=A1048577", "=XFE1", "=$AAAA$1",
        "=#REF!A2", "=#REF!$A$2+1", "=SUM(#REF!A2:A3)", "=SUM(A2:#REF!)", "=SUM(#REF!:#REF!)"
    ]
    for expression in broken {
        let result = try calculated([SheetCell("A1", .formula(expression, cached: .number(77)))])
        #expect(result.value(sheet: 0, address: "A1") == .error("#REF!"))
    }
}

@Test func spreadsheetNamesKeepHistoricalValuesWithoutMaskingErrors() throws {
    let result = try calculated([
        SheetCell("A1", .formula("=Amount2025", cached: .number(42))),
        SheetCell("A2", .formula("=A1+1")),
        SheetCell("A3", .formula("=1/0", cached: .number(42))),
        SheetCell("A4", .formula("=IF(FALSE,#REF!,9)", cached: .number(42))),
        SheetCell("A5", .formula("=\"#REF!\"", cached: .number(42))),
        SheetCell("A6", .formula("=IF(FALSE,#REF!A2,10)", cached: .number(42)))
    ])
    #expect(result.value(sheet: 0, address: "A1") == .number(42))
    #expect(result.warning(sheet: 0, address: "A1")?.contains("saved value") == true)
    #expect(result.value(sheet: 0, address: "A2") == .error("#N/A"))
    #expect(result.value(sheet: 0, address: "A3") == .error("#DIV/0!"))
    #expect(result.value(sheet: 0, address: "A4") == .number(9))
    #expect(result.value(sheet: 0, address: "A5") == .text("#REF!"))
    #expect(result.value(sheet: 0, address: "A6") == .number(10))
}
