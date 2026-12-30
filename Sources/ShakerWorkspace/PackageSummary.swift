import Foundation

/// Display metadata only. The file index comes from the selected directory,
/// never from target names, dependency declarations or manifest paths.
public struct PackageSummary: Encodable, Equatable, Sendable {
    public let name: String
    public let executables: [String]

    init?(source: Data) {
        guard source.count <= 65_536 else { return nil }
        var reader = ManifestText(input: Array(source)[...])
        guard let result = try? reader.package() else { return nil }
        name = result.name
        executables = result.executables
    }
}

/// A bounded, nonrecursive reader for the literal declarations in Slalom.
/// Reject the entire summary on unknown syntax, including trailing statements.
private struct ManifestText {
    var input: ArraySlice<UInt8>
    private enum Failure: Error { case unsupported }

    private mutating func skipTrivia() {
        while let byte = input.first {
            if [9, 10, 13, 32].contains(byte) {
                input.removeFirst()
            } else if input.starts(with: "//".utf8) {
                input = input.drop(while: { $0 != 10 && $0 != 13 })
            } else { break }
        }
    }

    private func identifierByte(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 95
    }

    private mutating func take(_ token: String) -> Bool {
        skipTrivia()
        guard input.starts(with: token.utf8) else { return false }
        let tail = input.dropFirst(token.utf8.count)
        if let last = token.utf8.last, identifierByte(last), let next = tail.first, identifierByte(next) {
            return false
        }
        input = tail
        return true
    }

    private mutating func expect(_ token: String) throws {
        guard take(token) else { throw Failure.unsupported }
    }

    private mutating func literal(path: Bool = false) throws -> String {
        try expect("\"")
        let bytes = input.prefix(while: { $0 != 34 })
        guard !bytes.isEmpty, bytes.count < input.count,
              bytes.allSatisfy({ identifierByte($0) || $0 == 45 || (path && ($0 == 46 || $0 == 47)) })
        else { throw Failure.unsupported }
        let value = String(decoding: bytes, as: UTF8.self)
        if path && value != "." {
            let parts = value.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { throw Failure.unsupported }
        }
        input = input.dropFirst(bytes.count + 1)
        return value
    }

    private mutating func strings(path: Bool = false) throws -> [String] {
        try expect("[")
        var result: [String] = []
        while !take("]") {
            result.append(try literal(path: path))
            if !take(",") { try expect("]"); break }
        }
        return result
    }

    private mutating func platforms() throws {
        try expect("[")
        while !take("]") {
            try expect(".")
            guard take("macOS") || take("iOS") else { throw Failure.unsupported }
            try expect("(")
            try expect(".")
            skipTrivia()
            guard input.first == 118 else { throw Failure.unsupported } // v14, v10_15
            input.removeFirst()
            let version = input.prefix { (48...57).contains($0) || $0 == 95 }
            guard !version.isEmpty else { throw Failure.unsupported }
            input = input.dropFirst(version.count)
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
    }

    mutating func package() throws -> (name: String, executables: [String]) {
        for token in ["import", "PackageDescription", "let", "package", "=", "Package", "(", "name", ":"] {
            try expect(token)
        }
        let name = try literal()
        try expect(",")
        if take("platforms") {
            try expect(":")
            try platforms()
            try expect(",")
        }
        var products: [String: String] = [:]
        var productNames = Set<String>()
        if take("products") {
            try expect(":")
            try expect("[")
            while !take("]") {
                try expect(".")
                let executable = take("executable")
                if !executable { try expect("library") }
                for token in ["(", "name", ":"] { try expect(token) }
                let product = try literal()
                guard productNames.insert(product).inserted else { throw Failure.unsupported }
                for token in [",", "targets", ":"] { try expect(token) }
                let targets = try strings()
                if executable {
                    guard targets.count == 1 else { throw Failure.unsupported }
                    products[product] = targets[0]
                }
                try expect(")")
                if !take(",") { try expect("]"); break }
            }
            try expect(",")
        }
        if take("dependencies") {
            for token in [":", "[", "]", ","] { try expect(token) }
        }
        for token in ["targets", ":", "["] { try expect(token) }
        var targets = Set<String>(), runnable = Set<String>(), dependencies = Set<String>()
        while !take("]") {
            try expect(".")
            let executable = take("executableTarget")
            guard executable || take("target") || take("testTarget") else { throw Failure.unsupported }
            for token in ["(", "name", ":"] { try expect(token) }
            let target = try literal()
            guard targets.insert(target).inserted else { throw Failure.unsupported }
            if executable { runnable.insert(target) }
            var fields = Set<String>()
            while take(",") {
                guard let key = ["dependencies", "path", "exclude", "sources"].first(where: { take($0) }),
                      fields.insert(key).inserted else { throw Failure.unsupported }
                try expect(":")
                switch key {
                case "dependencies": dependencies.formUnion(try strings())
                case "path": _ = try literal(path: true)
                default: _ = try strings(path: true)
                }
            }
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        try expect(")")
        skipTrivia()
        guard input.isEmpty, dependencies.isSubset(of: targets),
              Set(products.values).isSubset(of: runnable) else { throw Failure.unsupported }
        let implicit = runnable.subtracting(products.values)
        guard implicit.isDisjoint(with: productNames) else { throw Failure.unsupported }
        return (name, implicit.union(products.keys).sorted())
    }
}
