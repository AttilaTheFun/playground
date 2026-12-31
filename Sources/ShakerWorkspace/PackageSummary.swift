import Foundation

/// Display metadata only. The file index comes from the selected directory,
/// never from target names, dependency declarations or manifest paths.
public struct PackageSummary: Encodable, Equatable, Sendable {
    public let name: String
    /// Explicit products in manifest order, followed by SwiftPM's implicit
    /// executable products in the order their targets were declared.
    public let products: [Product]
    public let dependencies: [Dependency]
    public let executables: [String]

    public let executableTargets: [String: String]
    public let libraries: [String: [String]]
    public let targets: [String: Target]

    public struct Product: Identifiable, Encodable, Hashable, Sendable {
        public enum Kind: String, Encodable, Sendable { case executable, library }
        public var id: String { name }
        public let name: String
        public let kind: Kind
        public let targets: [String]
        public let inferred: Bool
    }

    public struct Dependency: Identifiable, Encodable, Hashable, Sendable {
        public var id: String { identity.lowercased() }
        public let identity: String
        public let requirement: String
        /// Referenced by this package, not a listing of the remote package.
        public fileprivate(set) var products: [String] = []

        // Only a fully pinned, unaliased declaration can identify a bundled
        // dependency. Never send URLs or local paths to the CLI or resolve them.
        fileprivate enum Pin: Hashable, Sendable {
            case exact(url: String, version: String)
            case revision(url: String, revision: String)
        }
        fileprivate let pin: Pin?
        private enum CodingKeys: CodingKey { case identity, requirement, products }

        /// Match a literal, unaliased SwiftPM `exact:` dependency.
        public func matches(url: String, exact: String) -> Bool {
            pin == .exact(url: url, version: exact)
        }

        func matches(url: String, revision: String) -> Bool {
            pin == .revision(url: url, revision: revision)
        }
    }

    public struct Target: Encodable, Equatable, Sendable {
        public enum Kind: String, Encodable, Sendable { case executable, regular, test, systemLibrary }
        public let kind: Kind
        public fileprivate(set) var dependencies: [String] = []
        public fileprivate(set) var productsByPackage: [String: [String]] = [:]
        public fileprivate(set) var path: String
        public fileprivate(set) var sources: [String]?
        public fileprivate(set) var exclude: [String] = []
        public fileprivate(set) var resources: [String] = []

        fileprivate func contains(_ file: String) -> Bool {
            guard kind != .systemLibrary else { return false }
            let prefix = path == "." ? "" : path + "/"
            guard file.hasPrefix(prefix) else { return false }
            let relative = file.dropFirst(prefix.count)
            func matches(_ entry: String) -> Bool {
                entry == "." || relative == entry || relative.hasPrefix(entry + "/")
            }
            return !exclude.contains(where: matches) && !resources.contains(where: matches)
                && (sources?.contains(where: matches) ?? true)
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
        products = result.products
        dependencies = result.dependencies
        var entries: [String: String] = [:]
        var modules: [String: [String]] = [:]
        for product in products {
            switch product.kind {
            case .executable: entries[product.name] = product.targets.first
            case .library: modules[product.name] = product.targets
            }
        }
        executableTargets = entries
        executables = executableTargets.keys.sorted()
        libraries = modules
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

    private mutating func packages() throws -> [PackageSummary.Dependency] {
        try expect("[")
        var identities = Set<String>()
        var result: [PackageSummary.Dependency] = []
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
            var requirement = "Local package"
            var pin: PackageSummary.Dependency.Pin?
            if remote {
                guard location.hasPrefix("https://") else { throw Failure.unsupported }
                try expect(",")
                guard let rule = ["from", "exact", "revision", "branch"].first(where: { take($0) })
                else { throw Failure.unsupported }
                try expect(":")
                let value = try literal(.dependency)
                requirement = rule.capitalized + " " + value
                if alias == nil {
                    if rule == "exact" { pin = .exact(url: location, version: value) }
                    if rule == "revision" { pin = .revision(url: location, revision: value) }
                }
            }
            guard let component = location.split(separator: "/").last else { throw Failure.unsupported }
            let inferred = remote && component.hasSuffix(".git") ? String(component.dropLast(4)) : String(component)
            let identity = alias ?? inferred
            guard !identity.isEmpty, identity != ".", identity != "..",
                  identities.insert(identity.lowercased()).inserted else { throw Failure.unsupported }
            result.append(.init(identity: identity, requirement: requirement, pin: pin))
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        return result
    }

    private mutating func resources() throws -> [String] {
        try expect("[")
        var paths: [String] = []
        while !take("]") {
            try expect(".")
            guard take("process") || take("copy") else { throw Failure.unsupported }
            try expect("(")
            let path = try literal(.path)
            guard path != "." else { throw Failure.unsupported }
            paths.append(path)
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        return paths
    }

    // Read literal syntax only, including Shaker's own zlib declaration.
    private mutating func providers() throws {
        try expect("[")
        while !take("]") {
            try expect(".")
            guard take("apt") || take("brew") else { throw Failure.unsupported }
            try expect("(")
            _ = try strings()
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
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
        name: String, products: [PackageSummary.Product], dependencies: [PackageSummary.Dependency],
        targets: [String: PackageSummary.Target]
    ) {
        for token in ["import", "PackageDescription", "let", "package", "=", "Package", "(", "name", ":"] {
            try expect(token)
        }
        let name = try literal(.title)
        var more = take(",")
        if more && take("platforms") {
            try expect(":")
            try platforms()
            more = take(",")
        }
        var products: [PackageSummary.Product] = []
        var productNames = Set<String>()
        if more && take("products") {
            try expect(":")
            try expect("[")
            while !take("]") {
                try expect(".")
                let executable = take("executable")
                if !executable { try expect("library") }
                for token in ["(", "name", ":"] { try expect(token) }
                let product = try literal()
                guard productNames.insert(product).inserted else { throw Failure.unsupported }
                try expect(",")
                if !executable && take("type") {
                    try expect(":")
                    try expect(".")
                    guard take("static") || take("dynamic") else { throw Failure.unsupported }
                    try expect(",")
                }
                try expect("targets")
                try expect(":")
                let targets = try strings()
                guard !targets.isEmpty, !executable || targets.count == 1 else { throw Failure.unsupported }
                products.append(.init(name: product, kind: executable ? .executable : .library,
                                      targets: targets, inferred: false))
                try expect(")")
                if !take(",") { try expect("]"); break }
            }
            more = take(",")
        }
        var packages: [PackageSummary.Dependency] = []
        if more && take("dependencies") {
            try expect(":")
            packages = try self.packages()
            more = take(",")
        }
        let identities = Set(packages.map(\.id))
        if more { for token in ["targets", ":", "["] { try expect(token) } }
        var targets: [String: PackageSummary.Target] = [:]
        var runnable: [String] = []
        while more && !take("]") {
            try expect(".")
            let kind: PackageSummary.Target.Kind
            if take("executableTarget") { kind = .executable }
            else if take("target") { kind = .regular }
            else if take("testTarget") { kind = .test }
            else if take("systemLibrary") { kind = .systemLibrary }
            else { throw Failure.unsupported }
            for token in ["(", "name", ":"] { try expect(token) }
            let id = try literal()
            guard targets[id] == nil else { throw Failure.unsupported }
            if kind == .executable { runnable.append(id) }
            let root = kind == .test ? "Tests" : "Sources"
            var target = PackageSummary.Target(kind: kind, path: root + "/" + id)
            let allowed = kind == .systemLibrary ? ["path", "pkgConfig", "providers"]
                : ["dependencies", "path", "exclude", "sources", "resources"]
            var fields = Set<String>()
            while take(",") {
                guard let key = allowed.first(where: { take($0) }),
                      fields.insert(key).inserted else { throw Failure.unsupported }
                try expect(":")
                switch key {
                case "providers": try providers()
                case "pkgConfig": _ = try literal()
                case "dependencies": try dependencies(of: &target, packages: identities)
                case "path": target.path = try literal(.path)
                case "exclude": target.exclude = try strings(path: true)
                case "resources": target.resources = try resources()
                default: target.sources = try strings(path: true)
                }
            }
            targets[id] = target
            try expect(")")
            if !take(",") { try expect("]"); break }
        }
        try expect(")")
        skipTrivia()
        guard input.isEmpty else { throw Failure.unsupported }

        var declared = Set<String>()
        for product in products {
            for id in product.targets {
                guard let target = targets[id] else { throw Failure.unsupported }
                switch product.kind {
                case .executable:
                    guard target.kind == .executable else { throw Failure.unsupported }
                    declared.insert(id)
                case .library:
                    guard target.kind == .regular || target.kind == .systemLibrary else { throw Failure.unsupported }
                }
            }
        }
        for id in runnable where !declared.contains(id) {
            guard productNames.insert(id).inserted else { throw Failure.unsupported }
            products.append(.init(name: id, kind: .executable, targets: [id], inferred: true))
        }
        var references: [String: Set<String>] = [:]
        for (id, var target) in targets {
            // A string dependency names a local target first. Only associate
            // an external product with an explicitly declared package.
            for name in target.dependencies where targets[name] == nil {
                guard identities.contains(name.lowercased()) else { throw Failure.unsupported }
                target.productsByPackage[name, default: []].append(name)
            }
            target.dependencies.removeAll { targets[$0] == nil }
            targets[id] = target
            for (package, names) in target.productsByPackage {
                references[package.lowercased(), default: []].formUnion(names)
            }
        }
        for index in packages.indices {
            packages[index].products = references[packages[index].id]?.sorted() ?? []
        }
        return (name, products, packages, targets)
    }
}
