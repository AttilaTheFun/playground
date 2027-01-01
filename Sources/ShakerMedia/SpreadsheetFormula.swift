import Foundation

/// A formula never resolves a named function or data source outside this
/// grammar. Operands are indexes so even a long operator chain has flat storage.
struct SheetFormula {
    struct Reference {
        var sheet: String?
        let address: SheetAddress
        let full: Range<Int>
        let column: Range<Int>
        let row: Range<Int>
    }

    enum Node {
        case literal(SheetValue)
        case cell(Reference)
        case range(Reference, Reference)
        case unary(String, Int)
        case binary(String, Int, Int)
        case call(String, [Int])
    }

    private var source: FormulaText
    private(set) var nodes = [Node]()
    private(set) var root = 0

    init(_ expression: String) throws {
        source = FormulaText(expression)
        guard take(61) else { throw FormulaFault.syntax }
        root = try parse(depth: 0)
        source.space()
        guard source.next == 0 else { throw FormulaFault.unsupported }
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        guard source.next == byte else { return false }
        source.index += 1
        return true
    }

    private mutating func append(_ node: Node) throws -> Int {
        guard nodes.count < 1024 else { throw FormulaFault.depth }
        nodes.append(node)
        return nodes.count - 1
    }

    private mutating func parse(minimum: Int = 1, depth: Int) throws -> Int {
        guard depth < 12 else { throw FormulaFault.depth }
        source.space()
        var left = try operand(depth: depth)
        while true {
            source.space()
            let rank: Int
            switch source.next {
            case 60, 61, 62: rank = 1       // comparisons
            case 38: rank = 2              // &
            case 43, 45: rank = 3          // + -
            case 42, 47: rank = 4          // * /
            case 94: rank = 5              // ^
            case 37: rank = 7              // postfix %
            default: return left
            }
            guard rank >= minimum else { return left }
            let begin = source.index
            source.index += 1
            if rank == 1, source.bytes[begin] != 61 {
                if source.next == 61 || (source.bytes[begin] == 60 && source.next == 62) { source.index += 1 }
            }
            let op = String(decoding: source.bytes[begin..<source.index], as: UTF8.self)
            if op == "%" { left = try append(.unary(op, left)) }
            else {
                let right = try parse(minimum: rank + 1, depth: depth + 1)
                left = try append(.binary(op, left, right))
            }
        }
    }

    private mutating func operand(depth: Int) throws -> Int {
        let start = source.index
        switch source.next {
        case 40: // parentheses
            source.index += 1
            let index = try parse(depth: depth + 1)
            guard take(41) else { throw FormulaFault.syntax }
            return index
        case 43, 45:
            let op = source.next == 45 ? "-" : "+"
            source.index += 1
            let child = try parse(minimum: 6, depth: depth + 1)
            return try append(.unary(op, child))
        case 34:
            guard let string = source.quoted(34) else { throw FormulaFault.syntax }
            return try append(.literal(.text(string)))
        case 35:
            guard takeReferenceError() else { throw FormulaFault.unsupported }
            source.space()
            if take(58) {
                source.space()
                if !takeReferenceError() { _ = try reference() }
            }
            return try append(.literal(.error("#REF!")))
        case 46, 48...57:
            while FormulaText.digit(source.next) { source.index += 1 }
            if take(46) { while FormulaText.digit(source.next) { source.index += 1 } }
            if take(69) || take(101) {
                if source.next == 43 || source.next == 45 { source.index += 1 }
                while FormulaText.digit(source.next) { source.index += 1 }
            }
            let number = String(decoding: source.bytes[start..<source.index], as: UTF8.self)
            guard let value = Double(number) else { throw FormulaFault.syntax }
            guard value.isFinite else { throw FormulaFault.numeric }
            return try append(.literal(.number(value)))
        default: break
        }
        if FormulaText.word(source.next) {
            let word = source.identifier().uppercased()
            source.space()
            if take(40) {
                var arguments = [Int]()
                source.space()
                if !take(41) {
                    repeat {
                        guard arguments.count < 255 else { throw FormulaFault.depth }
                        arguments.append(try parse(depth: depth + 1))
                    } while take(44)
                    guard take(41) else { throw FormulaFault.unsupported }
                }
                return try append(.call(word, arguments))
            }
            if source.next != 33, word == "TRUE" || word == "FALSE" {
                return try append(.literal(.boolean(word == "TRUE")))
            }
            source.index = start
        }
        let first = try reference()
        source.space()
        if take(58) {
            source.space()
            if takeReferenceError() { return try append(.literal(.error("#REF!"))) }
            var last = try reference()
            // Q1:Q3!A1 can denote a span of sheets even when Q1 looks
            // like a cell in the current sheet.
            if first.sheet == nil && last.sheet != nil { throw FormulaFault.unsupported }
            if last.sheet == nil { last.sheet = first.sheet }
            return try append(.range(first, last))
        }
        return try append(.cell(first))
    }

    // Deleting a sheet can leave the address after the broken qualifier,
    // as in #REF!$A$2. Keep an error operand so IF can skip an unused branch.
    private mutating func takeReferenceError() -> Bool {
        guard source.bytes[source.index...].starts(with: "#REF!".utf8) else { return false }
        source.index += 5
        _ = take(36)
        while FormulaText.letter(source.next) { source.index += 1 }
        _ = take(36)
        while FormulaText.digit(source.next) { source.index += 1 }
        return true
    }

    private mutating func reference() throws -> Reference {
        let start = source.index
        var sheet: String?
        if source.next == 39 {
            guard let name = source.quoted(39) else { throw FormulaFault.syntax }
            source.space()
            guard take(33), !name.contains("["), !name.contains(":") else { throw FormulaFault.unsupported }
            sheet = name
        } else if FormulaText.word(source.next) {
            let word = source.identifier()
            source.space()
            if take(33) { sheet = word }
            else { source.index = start }
        }
        source.space()
        let fixedColumn = take(36)
        let letters = source.index
        while FormulaText.letter(source.next) { source.index += 1 }
        let column = source.bytes[letters..<source.index]
        let fixedRow = take(36)
        let digits = source.index
        while FormulaText.digit(source.next) { source.index += 1 }
        guard !column.isEmpty, source.index > digits else { throw FormulaFault.unsupported }
        // An unanchored name like Amount2025 cannot be an Excel cell.
        // Treat it like any other unsupported name so its saved result is usable.
        if column.count > 3, !fixedColumn, !fixedRow { throw FormulaFault.unsupported }
        let row = source.bytes[digits..<source.index]
        let address = String(decoding: column + row, as: UTF8.self)
        guard let address = SheetAddress(address) else {
            // Excel allows references through XFD1048576. Do not expand the
            // local grid or confuse an unsupported coordinate with #REF!.
            if column.count <= 3, row.count <= 7, row.first != 48,
               column.reduce(0, { $0 * 26 + Int($1 & 0xdf) - 64 }) <= 16_384,
               row.reduce(0, { $0 * 10 + Int($1) - 48 }) <= 1_048_576 {
                throw FormulaFault.outsideGrid
            }
            throw FormulaFault.reference
        }
        return Reference(sheet: sheet, address: address, full: start..<source.index,
                         column: column.indices, row: digits..<source.index)
    }
}

enum FormulaFault: Error {
    case syntax, unsupported, depth, reference, outsideGrid, division, numeric, value, cycle(String), saved, propagated(String)

    var code: String {
        switch self {
        case .unsupported: "#NAME?"
        case .reference, .outsideGrid: "#REF!"
        case .division: "#DIV/0!"
        case .numeric: "#NUM!"
        case .cycle: "#CYCLE!"
        case .depth: "#LIMIT!"
        case .saved: "#N/A"
        case .syntax, .value: "#VALUE!"
        case .propagated(let code): code
        }
    }

    var explanation: String {
        switch self {
        case .syntax: "Check the formula syntax."
        case .unsupported: "This formula isn’t supported. Available functions are SUM, COUNT, MIN, MAX, AVERAGE and IF."
        case .reference: "Check the sheet name and cell address."
        case .outsideGrid: "This formula refers to cells outside the supported grid."
        case .division: "Division by zero."
        case .numeric: "The numeric result is out of range."
        case .cycle(let path): "Circular reference: " + path
        case .depth: "Shorten the range or simplify the formula."
        case .saved: "A referenced formula has only a saved value."
        case .value: "Check the types and number of arguments."
        case .propagated: "A referenced cell contains an error."
        }
    }
}
