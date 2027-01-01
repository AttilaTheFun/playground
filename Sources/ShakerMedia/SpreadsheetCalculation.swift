import Foundation

private struct SheetKey: Hashable {
    let sheet: Int
    let address: SheetAddress
}

public extension Spreadsheet {
    /// Recalculate once per workbook revision and reuse this indexed snapshot
    /// for grid lookups. It cannot modify formulas or their imported caches.
    /// A calculation limit leaves completed cells readable. Check warnings
    /// before relying on saved values for unfinished formulas.
    func calculated() throws -> Calculation {
        try validate()
        return try SheetEngine(self).run()
    }

    struct Calculation: Sendable {
        public let warnings: [String]
        let count: Int
        let date1904: Bool
        fileprivate let cells: [SheetKey: SheetCell]
        fileprivate let values: [SheetKey: SheetValue]
        fileprivate let issues: [SheetKey: String]

        public func cell(sheet: Int, address: String) -> SheetCell? {
            guard let address = SheetAddress(address) else { return nil }
            return cells[SheetKey(sheet: sheet, address: address)]
        }

        public func value(sheet: Int, address: String) -> SheetValue {
            guard (0..<count).contains(sheet), let address = SheetAddress(address) else { return .error("#REF!") }
            let key = SheetKey(sheet: sheet, address: address)
            return values[key] ?? cells[key]?.content.literal ?? .blank
        }

        public func warning(sheet: Int, address: String) -> String? {
            guard let address = SheetAddress(address) else { return nil }
            return issues[SheetKey(sheet: sheet, address: address)]
        }
    }
}

private final class SheetEngine {
    private let book: Spreadsheet
    private var names = [String: Int]()
    private var cells = [SheetKey: SheetCell]()
    private var values = [SheetKey: SheetValue]()
    private var faults = [SheetKey: FormulaFault]()
    private var issues = [SheetKey: String]()
    private var path = [SheetKey]()
    // A filled-down SUM can continue the last successful accumulation in
    // the same order. These prefixes live only for this immutable snapshot.
    private var columnSums = [SheetKey: (lastRow: Int, sum: Double)]()
    private var remaining = 500_000
    private var textBudget = Spreadsheet.textLimit
    private let deadline = ContinuousClock.now + .seconds(3)

    init(_ book: Spreadsheet) { self.book = book }

    private enum Limit: String, Error {
        case steps = "500,000-step"
        case time = "3-second"
        case text = "text"

        var message: String { "Reached the \(rawValue) calculation limit." }
    }

    func run() throws -> Spreadsheet.Calculation {
        var formulas = [SheetKey]()
        for (index, sheet) in book.sheets.enumerated() {
            names[sheet.name.lowercased()] = index
            for cell in sheet.cells {
                guard let address = SheetAddress(cell.address) else { throw SpreadsheetFailure.address }
                let key = SheetKey(sheet: index, address: address)
                cells[key] = cell
                if case .formula = cell.content { formulas.append(key) }
            }
        }
        // Resolve in stable order, independent of the dictionary hash seed.
        var warnings = [String]()
        var limit: Limit?
        for key in formulas {
            if values[key] == nil && limit == nil {
                do { try resolve(key) }
                catch let stopped as Limit { limit = stopped }
            }
            // resolve can complete a later dependency before reaching the
            // limit. Keep those values and all prior errors intact.
            if let limit, values[key] == nil, case .formula(_, let cached) = cells[key]?.content {
                values[key] = cached ?? .error("#LIMIT!")
                issues[key] = cached == nil ? limit.message : limit.message + " Showing a saved value that may be out of date."
            } else if let fault = faults[key] {
                let warning = issues[key] ?? fault.explanation
                issues[key] = warning
                if warnings.count < 128 { warnings.append(label(key) + " — " + warning) }
            }
        }
        if let limit {
            if warnings.count == 128 { warnings.removeLast() }
            warnings.insert(limit.message + " Unfinished formulas show saved values or #LIMIT! if none were saved. "
                + "Shorten the ranges or simplify the formulas.", at: 0)
        }
        try Task.checkCancellation()
        return Spreadsheet.Calculation(warnings: warnings, count: book.sheets.count, date1904: book.date1904, cells: cells,
                                       values: values, issues: issues)
    }

    private func label(_ key: SheetKey) -> String {
        book.sheets[key.sheet].name + "!" + key.address.name
    }

    private func checkTime() throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw Limit.time }
    }

    private func tick() throws {
        remaining -= 1
        guard remaining >= 0 else { throw Limit.steps }
        if remaining.isMultiple(of: 512) { try checkTime() }
    }

    private func key(_ ref: SheetFormula.Reference, in sheet: Int) throws -> SheetKey {
        guard let name = ref.sheet else { return SheetKey(sheet: sheet, address: ref.address) }
        guard let index = names[name.lowercased()] else { throw FormulaFault.reference }
        return SheetKey(sheet: index, address: ref.address)
    }

    private struct Pending: Error { let keys: [SheetKey] }

    private func value(_ key: SheetKey) throws -> SheetValue {
        try tick()
        if let fault = faults[key] { throw fault }
        if let result = values[key] { return result }
        guard let content = cells[key]?.content else { return .blank }
        if case .error(let code) = content { throw FormulaFault.propagated(code) }
        if let literal = content.literal { return literal }
        if let start = path.firstIndex(of: key) {
            let links = path[start...].prefix(6).map(label) + (path.count - start > 6 ? ["…"] : []) + [label(key)]
            throw FormulaFault.cycle(links.joined(separator: " → "))
        }
        guard path.count < 128 else { throw FormulaFault.depth }
        throw Pending(keys: [key])
    }

    // Keep the dependency chain on the heap, even for a small Wasm stack.
    // Only schedule references on the taken branch of a conditional.
    private func resolve(_ root: SheetKey) throws {
        try checkTime()
        path.append(root)
        var active = [SheetKey: SheetFormula]()
        var waiting = [SheetKey: ArraySlice<SheetKey>]()
        while let key = path.last {
            if let dependency = waiting[key]?.popFirst() {
                try tick()
                if values[dependency] == nil && active[dependency] == nil {
                    path.append(dependency)
                }
                continue
            }
            guard case let .formula(expression, cached) = cells[key]?.content else { throw SpreadsheetFailure.formula }
            do {
                let formula = try active[key] ?? SheetFormula(expression)
                active[key] = formula
                let result = try evaluate(formula, formula.root, sheet: key.sheet, depth: 0)
                values[key] = result == .blank ? .number(0) : result
            } catch let next as Pending {
                waiting[key] = next.keys[...]
                continue
            } catch let fault as FormulaFault {
                // A dependency cannot silently use a stale cache as a current
                // number. Its own cache may still be shown with the same warning.
                let allowSaved: Bool
                switch fault {
                case .syntax, .unsupported, .outsideGrid, .saved, .depth: allowSaved = true
                default: allowSaved = false
                }
                if allowSaved, let cached {
                    values[key] = cached
                    faults[key] = .saved
                    issues[key] = "Showing a saved value. " + fault.explanation
                } else {
                    values[key] = .error(fault.code)
                    faults[key] = fault
                }
            }
            active[key] = nil
            waiting[key] = nil
            path.removeLast()
        }
    }

    private func evaluate(_ formula: SheetFormula, _ index: Int, sheet: Int, depth: Int) throws -> SheetValue {
        try tick()
        guard depth < 16 else { throw FormulaFault.depth }
        func child(_ i: Int) throws -> SheetValue {
            try evaluate(formula, i, sheet: sheet, depth: depth + 1)
        }
        switch formula.nodes[index] {
        case .literal(.error("#REF!")): throw FormulaFault.reference
        case .literal(let result): return result
        case .cell(let ref): return try value(key(ref, in: sheet))
        case .range: throw FormulaFault.unsupported
        case let .unary(op, i):
            let n = try number(child(i))
            return .number(op == "-" ? -n : op == "%" ? n / 100 : n)
        case let .binary(op, i, j):
            return try binary(op, child(i), child(j))
        case .call("IF", let args):
            guard args.count == 2 || args.count == 3 else { throw FormulaFault.value }
            // The untaken branch neither reads cells nor creates cycles.
            if try number(child(args[0])) != 0 { return try child(args[1]) }
            return args.count == 3 ? try child(args[2]) : .boolean(false)
        case let .call(name, args):
            guard ["SUM", "COUNT", "MIN", "MAX", "AVERAGE"].contains(name) else { throw FormulaFault.unsupported }
            guard !args.isEmpty else { throw FormulaFault.value }
            var count = 0, total = 0.0
            func add(_ n: Double) {
                switch name {
                case "MIN": total = count == 0 ? n : min(total, n)
                case "MAX": total = count == 0 ? n : max(total, n)
                case "COUNT": break
                default: total += n
                }
                count += 1
            }
            func include(_ key: SheetKey) throws {
                do {
                    if case .number(let number) = try value(key) { add(number) }
                } catch let fault as FormulaFault {
                    if name == "COUNT" {
                        switch fault {
                        case .division, .value, .numeric, .propagated: return
                        default: break
                        }
                    }
                    throw fault
                }
            }
            for argument in args {
                switch formula.nodes[argument] {
                case .range(let first, let last):
                    let a = try key(first, in: sheet), b = try key(last, in: sheet)
                    guard a.sheet == b.sheet else { throw FormulaFault.unsupported }
                    let rows = min(a.address.row, b.address.row)...max(a.address.row, b.address.row)
                    let columns = min(a.address.column, b.address.column)...max(a.address.column, b.address.column)
                    guard rows.count * columns.count <= 100_000 else { throw FormulaFault.depth }
                    let start = SheetKey(sheet: a.sheet, address: SheetAddress(row: rows.lowerBound, column: columns.lowerBound))
                    let canResume = name == "SUM" && args.count == 1 && columns.count == 1
                    var nextRow = rows.lowerBound
                    if canResume, let prefix = columnSums[start], prefix.lastRow <= rows.upperBound {
                        total = prefix.sum
                        nextRow = prefix.lastRow + 1
                    }
                    // A dashboard can precede its data. Queue outstanding
                    // siblings together so SUM does not rescan the range
                    // once per cell. Ancestors stay on the active path and
                    // are diagnosed by value() when evaluation resumes.
                    var needed = [SheetKey]()
                    for r in nextRow..<(rows.upperBound + 1) {
                        for c in columns {
                            let key = SheetKey(sheet: a.sheet, address: SheetAddress(row: r, column: c))
                            if needed.isEmpty {
                                do { try include(key) }
                                catch let next as Pending { needed = next.keys }
                            } else {
                                try tick()
                                if values[key] == nil, case .formula = cells[key]?.content { needed.append(key) }
                            }
                        }
                    }
                    if !needed.isEmpty { throw Pending(keys: needed) }
                    if canResume && total.isFinite { columnSums[start] = (rows.upperBound, total) }
                case .cell(let ref): try include(key(ref, in: sheet))
                default:
                    let operand = try child(argument)
                    if name == "COUNT", case .text(let text) = operand, SheetCell.Content.decimal(text) == nil { continue }
                    add(try number(operand))
                }
            }
            if name == "COUNT" { return .number(Double(count)) }
            if name == "AVERAGE" {
                guard count != 0 else { throw FormulaFault.division }
                total /= Double(count)
            }
            guard total.isFinite else { throw FormulaFault.numeric }
            return .number(total)
        }
    }

    private func number(_ input: SheetValue) throws -> Double {
        switch input {
        case .blank: return 0
        case .number(let n): return n
        case .boolean(let b): return b ? 1 : 0
        case .text(let text):
            try charge(text.utf8.count)
            guard let value = SheetCell.Content.decimal(text) else { throw FormulaFault.value }
            return value
        case .error(let code): throw FormulaFault.propagated(code)
        }
    }

    private func charge(_ bytes: Int) throws {
        guard bytes <= textBudget else { throw Limit.text }
        textBudget -= bytes
    }

    private func binary(_ op: String, _ a: SheetValue, _ b: SheetValue) throws -> SheetValue {
        if op == "&" {
            let left = a.general, right = b.general
            let size = left.utf8.count + right.utf8.count
            guard size <= 32_767 else { throw FormulaFault.value }
            try charge(size)
            return .text(left + right)
        }
        if ["=", "<>", "<", ">", "<=", ">="].contains(op) {
            let order: Int
            switch (a, b) {
            case (.text(let x), .blank): order = x.isEmpty ? 0 : 1
            case (.blank, .text(let y)): order = y.isEmpty ? 0 : -1
            case let (.text(x), .text(y)):
                try charge(x.utf8.count + y.utf8.count)
                let x = x.lowercased(), y = y.lowercased()
                order = x == y ? 0 : x < y ? -1 : 1
            case let (.boolean(x), .boolean(y)): order = x == y ? 0 : x ? 1 : -1
            case (.boolean, _), (.text, .number): order = 1
            case (_, .boolean), (.number, .text): order = -1
            default:
                let x = try number(a), y = try number(b)
                let equal = x == y || SheetValue.number(x).general == SheetValue.number(y).general
                order = equal ? 0 : x < y ? -1 : 1
            }
            switch op {
            case "=": return .boolean(order == 0)
            case "<>": return .boolean(order != 0)
            case "<": return .boolean(order < 0)
            case ">": return .boolean(order > 0)
            case "<=": return .boolean(order <= 0)
            default: return .boolean(order >= 0)
            }
        }
        let x = try number(a), y = try number(b)
        let result: Double
        switch op {
        case "+": result = x + y
        case "-": result = x - y
        case "*": result = x * y
        case "^": result = pow(x, y)
        case "/":
            guard y != 0 else { throw FormulaFault.division }
            result = x / y
        default: throw FormulaFault.unsupported
        }
        guard result.isFinite else { throw FormulaFault.numeric }
        return .number(result)
    }
}
