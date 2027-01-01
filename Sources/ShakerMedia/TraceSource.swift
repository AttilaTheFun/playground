import Foundation

func traceNumber(_ value: Double) -> String {
    if let integer = Int(exactly: value) { return String(integer) }
    return String(value)
}

func traceHex(_ color: UInt32) -> String {
    String(("000000" + String(color, radix: 16, uppercase: true)).suffix(6))
}

extension TraceSettings {
    var literal: String {
        "TraceSettings(threshold: \(threshold), smoothing: \(smoothing), colors: \(colors), minimumArea: \(minimumArea))"
    }
}

extension VectorCommand {
    var literal: String {
        switch self {
        case .move(let x, let y): ".move(\(traceNumber(x)), \(traceNumber(y)))"
        case .line(let x, let y): ".line(\(traceNumber(x)), \(traceNumber(y)))"
        case .quad(let cx, let cy, let x, let y):
            ".quad(\(traceNumber(cx)), \(traceNumber(cy)), \(traceNumber(x)), \(traceNumber(y)))"
        case .close: ".close"
        }
    }
}

extension VectorImage {
    func literal(indent: String) -> String {
        let pathIndent = indent + "    "
        var code = "VectorImage(width: \(width), height: \(height), paths: ["
        for path in paths {
            code += "\n\(pathIndent)VectorPath(fill: 0x\(traceHex(path.fill)), commands: [\n"
            for command in path.commands { code += "\(pathIndent)    \(command.literal),\n" }
            code += "\(pathIndent)]),"
        }
        if !paths.isEmpty { code += "\n" + indent }
        return code + "])"
    }

    /// Standalone Swift for an ordinary package target importing ShakerMedia.
    /// Coordinates remain editable without any link to the source bitmap.
    public func swiftFactory(named name: String) throws -> String {
        guard (1...64).contains(name.utf8.count), let first = name.utf8.first, (65...90).contains(first),
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) })
        else { throw TraceFailure.name }
        try validate()
        return """
        import ShakerMedia

        public func make\(name)() -> VectorImage {
            \(literal(indent: "    "))
        }

        """
    }
}

extension RecipeReader {
    mutating func traceSettings() throws -> TraceSettings {
        try expect("TraceSettings(")
        try expect("threshold:")
        let threshold: Double = try number()
        try expect(",")
        try expect("smoothing:")
        let smoothing: Double = try number()
        try expect(",")
        try expect("colors:")
        let colors: Int = try number()
        try expect(",")
        try expect("minimumArea:")
        let area: Int = try number()
        try expect(")")
        let settings = TraceSettings(threshold: threshold, smoothing: smoothing, colors: colors, minimumArea: area)
        try settings.check()
        return settings
    }

    mutating func vectorImage() throws -> VectorImage {
        try expect("VectorImage(")
        try expect("width:")
        let width: Int = try number()
        try expect(",")
        try expect("height:")
        let height: Int = try number()
        try RGBImage.check(width, height)
        try expect(",")
        try expect("paths:")
        try expect("[")
        var paths = [VectorPath]()
        var remaining = VectorImage.commandLimit
        while !take("]") {
            guard paths.count < VectorImage.pathLimit else { throw TraceFailure.detail }
            try expect("VectorPath(")
            try expect("fill:")
            let color: UInt32
            if take("0x") {
                let hex = bytes.prefix(6)
                guard hex.count == 6, hex.allSatisfy({ (48...57).contains($0) || (65...70).contains($0 & 0xdf) }),
                      let value = UInt32(String(decoding: hex, as: UTF8.self), radix: 16)
                else { throw MediaFailure.invalidSource }
                color = value
                bytes = bytes.dropFirst(6)
            } else {
                color = try number()
            }
            try expect(",")
            try expect("commands:")
            try expect("[")
            var commands = [VectorCommand]()
            while !take("]") {
                guard remaining > 0 else { throw TraceFailure.detail }
                remaining -= 1
                commands.append(try vectorCommand())
                if !take(",") { try expect("]"); break }
            }
            try expect(")")
            paths.append(VectorPath(fill: color, commands: commands))
            if !take(",") { try expect("]"); break }
        }
        try expect(")")
        let result = VectorImage(width: width, height: height, paths: paths)
        try result.validate()
        return result
    }

    private mutating func vectorCommand() throws -> VectorCommand {
        if take(".close") { return .close }
        let move = take(".move(")
        let line = !move && take(".line(")
        if !move && !line { try expect(".quad(") }
        let a: Double = try number()
        try expect(",")
        let b: Double = try number()
        if move || line {
            try expect(")")
            return move ? .move(a, b) : .line(a, b)
        }
        try expect(",")
        let c: Double = try number()
        try expect(",")
        let d: Double = try number()
        try expect(")")
        return .quad(a, b, c, d)
    }
}
