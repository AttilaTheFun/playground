import Foundation

/// Display metadata only. The file index comes from the selected directory,
/// never from target names, dependency declarations or manifest paths.
public struct PackageSummary: Encodable, Equatable, Sendable {
    public let name: String
    public let executables: [String]

    public let executableTargets: [String: String]
    public let libraries: [String: [String]]
    public let targets: [String: Target]

    public struct Target: Encodable, Equatable, Sendable {
        public enum Kind: String, Encodable, Sendable { case executable, regular, test }
        public let kind: Kind
        public fileprivate(set) var dependencies: [String] = []
        public fileprivate(set) var productsByPackage: [String: [String]] = [:]
        public fileprivate(set) var path: String
        public fileprivate(set) var sources: [String]?
        public fileprivate(set) var exclude: [String] = []

        fileprivate func contains(_ file: String) -> Bool {
            let prefix = path == "." ? "" : path + "/"
            guard file.hasPrefix(prefix) else { return false }
            let relative = file.dropFirst(prefix.count)
            func matches(_ entry: String) -> Bool {
                entry == "." || relative == entry || relative.hasPrefix(entry + "/")
            }
            return !exclude.contains(where: matches) && (sources?.contains(where: matches) ?? true)
        }
    }

    /// Narrow an existing file index for browsing. Only local target edges
    /// contribute files. Even a local package dependency is outside the index.
    public func sourcePaths(for product: String, in paths: [String]) -> [String] {
        var pending = libraries[product] ?? []
        if let entry = executableTargets[product] { pending.append(entry) }
        var visited = Set<String>()
        var members: [Target] = []
        while let name = pending.popLast() {
            guard visited.insert(name).inserted, let target = targets[name] else { continue }
            members.append(target)
            pending += target.dependencies
        }
        return paths.filter { path in
            path != "Package.swift" && members.contains { $0.contains(path) }
        }
    }

    init?(source: Data) {
        guard source.count <= 65_536 else { return nil }
        var reader = ManifestText(input: Array(source)[...])
        guard let result = try? reader.package() else { return nil }
        name = result.name
        executableTargets = result.executables
        executables = executableTargets.keys.sorted()
        libraries = result.libraries
        targets = result.targets
    }
}

/// A bounded, nonrecursive reader for the literal package declarations.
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

    private enum Literal { case title, name, path, dependency }

    private mutating func literal(_ kind: Literal = .name) throws -> String {
        try expect("\"")
        let bytes = input.prefix(while: { $0 != 34 })
        guard !bytes.isEmpty, bytes.count < input.count,
              bytes.allSatisfy({ byte in
                  if kind == .title { return byte >= 32 && byte != 92 && byte != 127 }
                  return identifierByte(byte) || byte == 45 || (kind != .name && (byte == 46 || byte == 47))
                  || (kind == .dependency && byte == 58) })
        else { throw Failure.unsupported }
        let value = String(decoding: bytes, as: UTF8.self)
        if kind == .path && value != "." {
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
            result.append(try literal(path ? .path : .name))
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

    // Only remember package identities. Discard locations here, so neither
    // the browser nor the CLI can use a dependency path to read more files.
    private mutating func packages() throws -> Set<String> {
        try expect("[")
        var identities = Set<String>()
        while !take("]") {
            for token in [".", "package", "("] { try expect(token) }
            var alias: String?
            if take("name") {
                try expect(":")
                alias = try literal()
                try expect(",")
            }
            let remote = take("url")
            if !remote { try expect("path") }
            try expect(":")
            let location = try literal(.dependency)
            if remote {
                guard location.hasPrefix("https://") else { throw Failure.unsupported }
                try expect(",")
                guard take("from") || take("exact") else { throw Failure.unsupported }
                try expect(":")
                _ = try literal(.dependency)
            }
            guard let component = location.split(separator: "/").last else { throw Failure.unsupported }
            let inferred = remote && component.hasSuffix(".git") ? String(component.dropLast(4)) : String(component)
            let identity = (alias ?? inferred).lowercased()
            guard !identity.isEmpty, identities.insert(identity).inserted else { throw Failure.unsupported }
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        return identities
    }

    private mutating func dependencies(of target: inout PackageSummary.Target, packages: Set<String>) throws {
        try expect("[")
        while !take("]") {
            if take(".") {
                for token in ["product", "(", "name", ":"] { try expect(token) }
                let product = try literal()
                for token in [",", "package", ":"] { try expect(token) }
                let package = try literal()
                guard packages.contains(package.lowercased()) else { throw Failure.unsupported }
                target.productsByPackage[package, default: []].append(product)
                try expect(")")
            } else {
                target.dependencies.append(try literal())
            }
            if !take(",") { try expect("]"); break }
        }
    }

    mutating func package() throws -> (
        name: String, executables: [String: String], libraries: [String: [String]], targets: [String: PackageSummary.Target]
    ) {
        for token in ["import", "PackageDescription", "let", "package", "=", "Package", "(", "name", ":"] {
            try expect(token)
        }
        let name = try literal(.title)
        try expect(",")
        if take("platforms") {
            try expect(":")
            try platforms()
            try expect(",")
        }
        var products: [String: String] = [:]
        var libraries: [String: [String]] = [:]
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
                } else {
                    guard !targets.isEmpty else { throw Failure.unsupported }
                    libraries[product] = targets
                }
                try expect(")")
                if !take(",") { try expect("]"); break }
            }
            try expect(",")
        }
        var identities = Set<String>()
        if take("dependencies") {
            try expect(":")
            identities = try packages()
            try expect(",")
        }
        for token in ["targets", ":", "["] { try expect(token) }
        var targets: [String: PackageSummary.Target] = [:]
        while !take("]") {
            try expect(".")
            let kind: PackageSummary.Target.Kind
            if take("executableTarget") { kind = .executable }
            else if take("target") { kind = .regular }
            else if take("testTarget") { kind = .test }
            else { throw Failure.unsupported }
            for token in ["(", "name", ":"] { try expect(token) }
            let id = try literal()
            guard targets[id] == nil else { throw Failure.unsupported }
            let root = kind == .test ? "Tests" : "Sources"
            var target = PackageSummary.Target(kind: kind, path: root + "/" + id)
            var fields = Set<String>()
            while take(",") {
                guard let key = ["dependencies", "path", "exclude", "sources"].first(where: { take($0) }),
                      fields.insert(key).inserted else { throw Failure.unsupported }
                try expect(":")
                switch key {
                case "dependencies": try dependencies(of: &target, packages: identities)
                case "path": target.path = try literal(.path)
                case "exclude": target.exclude = try strings(path: true)
                default: target.sources = try strings(path: true)
                }
            }
            targets[id] = target
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        try expect(")")
        skipTrivia()
        let runnable = Set(targets.keys.filter { targets[$0]?.kind == .executable })
        guard input.isEmpty,
              targets.values.allSatisfy({ $0.dependencies.allSatisfy { targets[$0] != nil } }),
              libraries.values.allSatisfy({ $0.allSatisfy { targets[$0]?.kind == .regular } }),
              Set(products.values).isSubset(of: runnable) else { throw Failure.unsupported }
        let implicit = runnable.subtracting(products.values)
        guard implicit.isDisjoint(with: productNames) else { throw Failure.unsupported }
        for target in implicit { products[target] = target }
        return (name, products, libraries, targets)
    }
}
