extension OfficeXML {
    /// DrawingML defines nine paragraph levels, numbered from zero.
    var presentationLevel: Int { min(8, max(0, Int(attributes["lvl"] ?? "") ?? 0)) }
}

/// One numbering sequence per indentation level in a single text body.
/// Deck holds plain text, so retain visible markers and make them editable.
struct PowerPointList {
    private struct Counter {
        let scheme: String
        let start: Int
        var number: Int
    }

    private var counters = [Counter?](repeating: nil, count: 9)

    private func roman(_ value: Int) -> String {
        var number = value, result = ""
        for (amount, digits) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"),
                                 (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"),
                                 (5, "V"), (4, "IV"), (1, "I")] {
            result += String(repeating: digits, count: number / amount)
            number %= amount
        }
        return result
    }

    mutating func prefix(_ paragraph: OfficeXML, level: Int, levels: [OfficeXML], warn: (String) -> Void) -> String {
        guard paragraph.children.contains(where: { $0[ppt: "t"]?.text.isEmpty == false }) else { return "" }
        for i in (level + 1)..<counters.count { counters[i] = nil }
        let bullet = levels.lazy.compactMap { node in
            node.children.first { ["buNone", "buChar", "buAutoNum", "buBlip"].contains($0.name) }
        }.first
        if bullet?.name != "buAutoNum" { counters[level] = nil }
        guard let bullet, bullet.name != "buNone" else { return "" }
        let marker: String
        if bullet.name == "buAutoNum" {
            let raw = bullet.attributes["type"] ?? "arabicPeriod"
            let scheme = raw.utf8.count <= 64 ? raw : "arabicPeriod"
            let start = Int(bullet.attributes["startAt"] ?? "").flatMap { (1...32767).contains($0) ? $0 : nil }
            var count = Counter(scheme: scheme, start: start ?? 1, number: start ?? 1)
            if let previous = counters[level], previous.scheme == scheme, start == nil || previous.start == start {
                count = previous
                count.number += 1
            }
            counters[level] = count
            let number = count.number
            let digits: String
            if scheme.hasPrefix("roman"), number <= 3999 {
                let roman = roman(number)
                digits = scheme.hasPrefix("romanLc") ? roman.lowercased() : roman
            } else if scheme.hasPrefix("alpha"), number <= 26,
               let letter = Unicode.Scalar((scheme.hasPrefix("alphaUc") ? 64 : 96) + number) {
                digits = String(letter)
            } else {
                if !scheme.hasPrefix("arabic") { warn("Some list numbers were converted to decimal digits.") }
                digits = String(number)
            }
            if scheme.hasSuffix("ParenBoth") { marker = "(\(digits))" }
            else if scheme.hasSuffix("ParenR") { marker = digits + ")" }
            else if scheme.hasSuffix("Plain") { marker = digits }
            else { marker = digits + "." }
        } else if let raw = bullet.attributes["char"], raw.utf8.count <= 4,
                  let scalar = raw.unicodeScalars.first, raw.unicodeScalars.count == 1,
                  scalar.value > 32, !(0xE000...0xF8FF).contains(scalar.value) {
            marker = raw
        } else {
            marker = "•"
            warn("Picture and symbol bullets were replaced with dots.")
        }
        warn("List markers became editable text. Numbering and indentation are fixed.")
        return String(repeating: "    ", count: level) + marker + " "
    }
}
