import Foundation

extension SheetValue {
    // Keep full-precision display for editing and serialization. General,
    // concatenation and comparisons share the same 15 significant digits.
    var general: String {
        guard case .number(let n) = self, n.isFinite else { return display }
        if abs(n) < 1e15 && n.rounded() == n { return String(Int64(n)) }
        return String(format: "%.15g", n)
    }
}

public struct SheetStyle: Hashable, Sendable {
    public enum Alignment: String, CaseIterable, Sendable { case automatic, left, center, right }
    public enum Format: String, CaseIterable, Sendable {
        case general, integer, decimal, percent, currency, date, time, dateTime
    }

    public var bold: Bool
    public var italic: Bool
    public var fontSize: Double
    public var color: UInt32
    public var fill: UInt32?
    public var alignment: Alignment
    public var format: Format

    public init(bold: Bool = false, italic: Bool = false, fontSize: Double = 11,
                color: UInt32 = 0, fill: UInt32? = nil, alignment: Alignment = .automatic,
                format: Format = .general) {
        self.bold = bold
        self.italic = italic
        self.fontSize = fontSize
        self.color = color
        self.fill = fill
        self.alignment = alignment
        self.format = format
    }

    /// Display is locale independent. Currency means USD, percent scales the
    /// underlying fraction by 100. Pass the workbook's epoch for dates.
    public func formatted(_ value: SheetValue, date1904: Bool = false) -> String {
        guard case .number(let number) = value, number.isFinite else { return value.display }
        switch format {
        case .general: return value.general
        case .date, .time, .dateTime:
            guard number >= 0, number < (date1904 ? 2_957_004 : 2_958_466) else { return value.display }
            let whole = Int(number)
            let seconds = Int(((number - Double(whole)) * 86400).rounded())
            let day = whole + (date1904 ? 1462 : 0)
            if format == .date { return date(Double(day)) ?? value.display }
            func padded(_ n: Int) -> String { (n < 10 ? "0" : "") + String(n) }
            let time = padded(seconds / 3600 % 24) + ":" + padded(seconds / 60 % 60) + ":" + padded(seconds % 60)
            if format == .time { return time }
            guard let prefix = date(Double(day + seconds / 86400)) else { return value.display }
            return prefix + " " + time
        case .integer: return SheetValue.number(number.rounded()).display
        case .decimal, .percent, .currency:
            let factor = format == .percent ? 10_000.0 : 100.0
            let scaled = abs(number) * factor
            guard scaled < 9_007_199_254_740_992 else { return value.display }
            // Compare in the original scale. Multiplication alone can move
            // a half-cent such as 1.005 just below its rounding boundary.
            let whole = scaled.rounded(.down)
            let roundUp = scaled != whole && abs(number) >= (whole + 0.5) / factor
            let units = Int64(whole) + (roundUp ? 1 : 0)
            var result = number < 0 && units != 0 ? "-" : ""
            if format == .currency { result += "$" }
            result += String(units / 100) + (units % 100 < 10 ? ".0" : ".") + String(units % 100)
            if format == .percent { result += "%" }
            return result
        }
    }

    private static func days(before year: Int) -> Int {
        let n = year - 1
        return 365 * n + n / 4 - n / 100 + n / 400
    }

    private static func monthLengths(_ year: Int) -> [Int] {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    }

    /// Only for explicitly typed XLSX dates. Workbook serials have no time
    /// zone, so retain offset-qualified or out-of-epoch inputs as text.
    static func isoSerial(_ text: String, date1904: Bool) -> (Double, Format)? {
        guard (5...29).contains(text.utf8.count) else { return nil }
        var bytes = Array(text.utf8)[...]
        func take(_ token: Character) -> Bool {
            guard let byte = token.asciiValue, bytes.first == byte else { return false }
            bytes = bytes.dropFirst()
            return true
        }
        func digits(_ count: Int) -> Int? {
            guard bytes.count >= count else { return nil }
            var result = 0
            for byte in bytes.prefix(count) {
                guard (48...57).contains(byte) else { return nil }
                result = result * 10 + Int(byte - 48)
            }
            bytes = bytes.dropFirst(count)
            return result
        }
        let hasDate = bytes[4] == Character("-").asciiValue
        var serial = 0
        if hasDate {
            guard let year = digits(4), year >= (date1904 ? 1904 : 1900),
                  take("-"), let month = digits(2), (1...12).contains(month),
                  take("-"), let day = digits(2) else { return nil }
            let lengths = monthLengths(year)
            guard (1...lengths[month - 1]).contains(day) else { return nil }
            serial = days(before: year) - days(before: 1900) + lengths.prefix(month - 1).reduce(0, +) + day
            if serial >= 60 { serial += 1 } // Excel reserves serial 60 for 1900-02-29.
            if date1904 { serial -= 1462 }
            if bytes.isEmpty { return (Double(serial), .date) }
            guard take("T") else { return nil }
        }
        guard let hours = digits(2), hours < 24, take(":"), let minutes = digits(2), minutes < 60 else { return nil }
        var seconds = Double(hours * 3600 + minutes * 60)
        if take(":") {
            guard let whole = digits(2), whole < 60 else { return nil }
            seconds += Double(whole)
            if take(".") {
                let count = bytes.count
                guard (1...9).contains(count), let fraction = digits(count) else { return nil }
                seconds += Double(fraction) / (0..<count).reduce(1.0) { n, _ in n * 10 }
            }
        }
        let value = Double(serial) + seconds / 86400
        guard bytes.isEmpty, value < (date1904 ? 2_957_004 : 2_958_466) else { return nil }
        return (value, hasDate ? .dateTime : .time)
    }

    private func date(_ number: Double) -> String? {
        guard number >= 0, number < 2_958_466 else { return nil }
        let serial = Int(number)
        if serial == 0 { return "1899-12-31" }
        // Excel reserves a serial for this nonexistent day.
        if serial == 60 { return "1900-02-29" }
        let elapsed = serial - (serial > 60 ? 2 : 1)
        let day = Self.days(before: 1900) + elapsed
        var year = 1900 + Int(Double(elapsed) / 365.2425)
        if day < Self.days(before: year) { year -= 1 }
        if day >= Self.days(before: year + 1) { year += 1 }
        var index = day - Self.days(before: year)
        func padded(_ n: Int) -> String { (n < 10 ? "0" : "") + String(n) }
        for (month, length) in Self.monthLengths(year).enumerated() {
            if index < length { return "\(year)-\(padded(month + 1))-\(padded(index + 1))" }
            index -= length
        }
        return nil
    }
}

public extension Spreadsheet {
    /// Change a count on the first sheet or a price on the second to
    /// recalculate the cost of a small poster run.
    static var starter: Self {
        let heading = SheetStyle(bold: true, color: 0xffffff, fill: 0x184a48)
        let count = SheetStyle(fill: 0xe7f4ef, alignment: .center, format: .integer)
        let price = SheetStyle(fill: 0xe7f4ef, format: .currency)
        let money = SheetStyle(format: .currency)
        let total = SheetStyle(bold: true, fill: 0xffdfac, format: .currency)
        let posters = Worksheet(name: "Posters", cells: [
            SheetCell("A1", .text("Item"), style: heading),
            SheetCell("B1", .text("Qty"), style: heading),
            SheetCell("C1", .text("Cost"), style: heading),
            SheetCell("A2", .text("Paper")),
            SheetCell("B2", .number(40), style: count),
            SheetCell("C2", .formula("=B2*Prices!B2"), style: money),
            SheetCell("A3", .text("Ink")),
            SheetCell("B3", .number(3), style: count),
            SheetCell("C3", .formula("=B3*Prices!B3"), style: money),
            SheetCell("A4", .text("Tubes")),
            SheetCell("B4", .number(8), style: count),
            SheetCell("C4", .formula("=B4*Prices!B4"), style: money),
            SheetCell("A5", .text("Total"), style: total),
            SheetCell("C5", .formula("=SUM(C2:C4)"), style: total),
        ], columnWidths: [1: 85, 2: 56, 3: 88], rowHeights: [1: 28, 5: 28])
        let prices = Worksheet(name: "Prices", cells: [
            SheetCell("A1", .text("Item"), style: heading),
            SheetCell("B1", .text("Unit price"), style: heading),
            SheetCell("A2", .text("Paper")),
            SheetCell("B2", .number(0.35), style: price),
            SheetCell("A3", .text("Ink")),
            SheetCell("B3", .number(8), style: price),
            SheetCell("A4", .text("Tubes")),
            SheetCell("B4", .number(2.5), style: price),
        ], columnWidths: [1: 85, 2: 110], rowHeights: [1: 28])
        return Spreadsheet(sheets: [posters, prices])
    }
}
