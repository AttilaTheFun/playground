#if os(macOS) || os(Linux)
import Foundation

/// An immutable review of one product. The only manifest SwiftPM receives
/// for the local package is generated here from the bounded literal reader.
/// No project directory, configuration, lock file or build cache is passed
/// through to SwiftPM.
public struct NativeProductPlan: Sendable {
    public let product: String
    public let buildOnly: Bool
    /// Inspect only this executable’s reviewed sources. A UI dependency,
    /// a library or another app in the package must never turn a CLI into a GUI.
    public let launchesSwiftUIApp: Bool
    /// Only remote releases appear here. A local folder is listed separately
    /// so the user can review its origin before granting execution.
    public let dependencies: [String]
    public let localPackages: [URL]
    public let usesMacros: Bool
    public let files: [String: Data]
    public let project: URL
    private let inventories: [(root: String, prefix: String, paths: [String])]

    public enum Issue: LocalizedError, Sendable {
        case unsupported, dependency(String), localPackage(String, at: URL), changed, missing(String), cancelled, failed(Int32)

        public var errorDescription: String? {
            switch self {
            case .unsupported:
                "Select a Swift executable or library with literal package declarations."
            case .dependency(let name):
                "Choose a published GitHub release of \(name) using an exact version without a package alias."
            case .localPackage(let name, _):
                "Select the package folder for \(name) to include its saved files in this build."
            case .changed:
                "Save your changes and reopen the product to review its current files."
            case .missing(let name):
                "No indexed Swift source or resource was found for \(name)."
            case .cancelled:
                "Stopped."
            case .failed(let code):
                "Build failed with exit status \(code)."
            }
        }
    }

    /// Each additional folder must be an explicit user selection for this
    /// review. A path in a manifest cannot authorize reading a sibling.
    public init(package: SwiftPackageFolder, product: String, buildOnly: Bool = false,
                localPackages: [PackageDirectory] = []) throws {
        guard let summary = package.summary, !product.hasPrefix("-"),
              let selection = summary.products.first(where: { $0.name == product })
        else { throw Issue.unsupported }
        guard package.unsavedCount == 0,
              try ProjectExport.read("Package.swift", in: package.directory, limit: 65_536) == package.manifestBytes,
              let current = try SwiftPackageFolder(opening: package.directory, includingResources: true),
              current.manifestBytes == package.manifestBytes, current.paths == package.paths,
              let inventory = current.inventory, inventory.omission == nil else { throw Issue.changed }

        self.product = product
        self.project = package.root
        self.buildOnly = buildOnly || selection.kind == .library

        let graph = try NativeProductGraph(root: current, grants: localPackages)
        try graph.select(product)
        let snapshot = try graph.snapshot()
        files = snapshot
        let entryTargets = selection.targets.compactMap { summary.targets[$0] }
        launchesSwiftUIApp = !self.buildOnly && current.paths.contains { path in
            guard path.hasSuffix(".swift"), path != "Package.swift", path != "Editor.swift",
                  entryTargets.contains(where: { $0.contains(path) }), let data = snapshot[path],
                  let source = String(data: data, encoding: .utf8) else { return false }
            return ProjectPreview.entry(in: source) == .app
        }
        dependencies = graph.releases.sorted()
        self.localPackages = graph.packages.dropFirst().map { $0.folder.root }
        usesMacros = graph.packages.contains { $0.usesMacros }
        inventories = graph.packages.map {
            ($0.folder.root.path + "/", $0.prefix, $0.folder.paths + $0.inventory.resourcePaths)
        }
    }

    /// Include marks from every indexed target, even if a different product
    /// is selected. Only staged paths have reviewable bytes in this plan.
    public func pendingFiles(in review: PreviewReview) -> [String] {
        guard !review.isEmpty else { return [] }
        let marked = Set(review.paths)
        var result = [String: String]()
        for package in inventories {
            for path in package.paths {
                let source = package.root + path
                guard marked.contains(source) else { continue }
                // A nested package may also appear in the outer inventory.
                // Prefer the path whose bytes actually enter this build.
                let staged = package.prefix + path
                if result[source] == nil || files[staged] != nil { result[source] = staged }
            }
        }
        return result.values.sorted()
    }

    public struct ReviewPage: Sendable {
        public let text: String
        public let isHex: Bool
        public let pageCount: Int
    }

    /// Decode just the selected page of the immutable build input. A large
    /// resource must never expand into a single unbounded text view.
    public func reviewPage(for path: String, page: Int = 0) -> ReviewPage? {
        guard let bytes = files[path] else { return nil }
        let size = 8_192
        let count = max(1, (bytes.count + size - 1) / size)
        guard (0..<count).contains(page) else { return nil }
        func boundary(_ index: Int) -> Int {
            guard index < bytes.endIndex else { return bytes.endIndex }
            // Keep a UTF-8 scalar together. Bound lookback for binary data.
            var offset = index
            while offset > max(bytes.startIndex, index - 3), bytes[offset] & 0xC0 == 0x80 {
                offset -= 1
            }
            return offset
        }
        let start = bytes.startIndex + page * size
        let slice = bytes[boundary(start)..<boundary(start + size)]
        if let text = String(data: slice, encoding: .utf8),
           !text.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) }) {
            return ReviewPage(text: text, isHex: false, pageCount: count)
        }
        let digits = Array("0123456789ABCDEF".utf8)
        var output = [UInt8]()
        for (offset, byte) in slice.enumerated() {
            if offset > 0 { output.append(offset.isMultiple(of: 16) ? 10 : 32) }
            output.append(digits[Int(byte >> 4)])
            output.append(digits[Int(byte & 15)])
        }
        return ReviewPage(text: String(decoding: output, as: UTF8.self), isHex: true, pageCount: count)
    }
}

/// Plan one closure of local SwiftPM products. Collect the union of required
/// products first so that a shared dependency gets just one staged package.
private final class NativeProductGraph {
    typealias Issue = NativeProductPlan.Issue
    static let staging = "ShakerLocalPackages"

    final class Package {
        let folder: SwiftPackageFolder
        let summary: PackageSummary
        let inventory: PackageInventory
        let number: Int
        var products = Set<String>()
        var targets = Set<String>()
        var locals: [String: Int] = [:]
        var remotes: [String: String] = [:]
        var name: String { number == 0 ? "LocalBuild" : "ShakerLocal\(number)" }
        var prefix: String { number == 0 ? "" : "\(staging)/\(name)/" }
        var usesMacros: Bool { targets.contains { summary.targets[$0]?.kind == .macro } }

        init(_ folder: SwiftPackageFolder, number: Int) throws {
            guard let summary = folder.summary else { throw Issue.unsupported }
            guard let inventory = folder.inventory, inventory.omission == nil else { throw Issue.changed }
            self.folder = folder
            self.number = number
            self.inventory = inventory
            self.summary = summary
        }
    }

    private let grants: [PackageDirectory]
    private(set) var packages = [Package]()
    private(set) var releases = Set<String>()
    private var remainingIndex = 50_000

    init(root: SwiftPackageFolder, grants: [PackageDirectory]) throws {
        self.grants = grants
        _ = try add(root)
    }

    private func add(_ folder: SwiftPackageFolder) throws -> Int {
        let item = try Package(folder, number: packages.count)
        remainingIndex -= folder.paths.count + item.inventory.directories.count + item.inventory.resourcePaths.count
        guard remainingIndex >= 0 else { throw ProjectExportError.tooLarge }
        packages.append(item)
        return item.number
    }

    func select(_ product: String) throws {
        var pending = [(0, product)]
        while let (index, product) = pending.popLast() {
            try Task.checkCancellation()
            let item = packages[index]
            guard item.products.insert(product).inserted else { continue }
            guard let selection = item.summary.products.first(where: { $0.name == product }),
                  index == 0 || selection.kind == .library else { throw Issue.missing(product) }
            var targets = selection.targets
            while let name = targets.popLast() {
                guard item.targets.insert(name).inserted else { continue }
                guard !name.hasPrefix("-"), let target = item.summary.targets[name],
                      [.regular, .executable, .macro].contains(target.kind) else { throw Issue.unsupported }
                targets += target.dependencies
                for key in target.productsByPackage.keys.sorted() {
                    let id = key.lowercased()
                    guard let dependency = item.summary.dependencies.first(where: { $0.id == id })
                    else { throw Issue.unsupported }
                    if let path = dependency.localPath {
                        let next = try item.locals[id] ?? resolve(path, named: dependency.identity, from: item)
                        item.locals[id] = next
                        pending += (target.productsByPackage[key] ?? []).map { (next, $0) }
                    } else {
                        guard let release = dependency.exactRelease, Self.validRelease(release.url, release.version)
                        else { throw Issue.dependency(dependency.identity) }
                        item.remotes[id] = ".package(url: \"\(release.url)\", exact: \"\(release.version)\")"
                        releases.insert("\(release.url)  \(release.version)")
                    }
                }
            }
        }
        var completed = Set<Int>()
        func visit(_ index: Int, ancestors: Set<Int>) throws {
            guard !completed.contains(index) else { return }
            guard !ancestors.contains(index) else { throw Issue.unsupported }
            for child in packages[index].locals.values {
                try visit(child, ancestors: ancestors.union([index]))
            }
            completed.insert(index)
        }
        try visit(0, ancestors: [])
    }

    /// Resolve spelling before doing any I/O. Parent components may only
    /// precede real names. They never grant access to the named directory.
    private func resolve(_ path: String, named name: String, from item: Package) throws -> Int {
        guard !path.hasPrefix("/"), !path.contains(":"), path.utf8.count <= 4_096
        else { throw ProjectExportError.unsafePath }
        var parent = item.folder.root
        var components = [String]()
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            if part == "." { continue }
            if part == ".." && components.isEmpty && parent.path != "/" {
                parent.deleteLastPathComponent()
                continue
            }
            guard !part.isEmpty, !part.hasPrefix("."), !part.hasPrefix("bazel-"),
                  !["build", "DerivedData", "node_modules", "Pods", "Carthage"].contains(part)
            else { throw ProjectExportError.unsafePath }
            components.append(String(part))
        }
        guard !components.isEmpty, components.count <= 64 else { throw ProjectExportError.unsafePath }
        let url = parent.appendingPathComponent(components.joined(separator: "/"), isDirectory: true)
        if let previous = packages.firstIndex(where: { $0.folder.root.path.utf8.elementsEqual(url.path.utf8) }) {
            return previous
        }
        guard packages.count < 32 else { throw ProjectExportError.tooLarge }

        let directory: PackageDirectory
        let manifest: Data
        // An indexed directory and a regular manifest are both required.
        // Pin every component of the read under its existing grant.
        if let owner = packages.first(where: { url.path.utf8.starts(with: ($0.folder.root.path + "/").utf8) }) {
            let relative = String(url.path.dropFirst(owner.folder.root.path.count + 1))
            let file = relative + "/Package.swift"
            guard owner.inventory.directories.contains(relative), owner.folder.paths.contains(file)
            else { throw Issue.missing(name) }
            manifest = try ProjectExport.read(file, in: owner.folder.directory, limit: 65_536)
            guard let opened = try PackageDirectory(opening: url, matching: url.path) else { throw Issue.changed }
            directory = opened
        } else {
            guard let approved = grants.first(where: { $0.url.path.utf8.elementsEqual(url.path.utf8) })
            else { throw Issue.localPackage(name, at: url) }
            directory = approved
            manifest = try ProjectExport.read("Package.swift", in: approved, limit: 65_536)
        }
        guard let folder = try SwiftPackageFolder(opening: directory, includingResources: true),
              folder.manifestBytes == manifest else { throw Issue.unsupported }
        return try add(folder)
    }

    func snapshot() throws -> [String: Data] {
        var files = [String: Data]()
        var names = Set<String>()
        var remaining = ProjectExport.limit
        func store(_ data: Data, at path: String) throws {
            _ = try ProjectExport.components(path)
            guard names.insert(path.lowercased()).inserted else { throw ProjectExportError.unsafePath }
            guard names.count <= PackageInventory.entryLimit, data.count <= remaining
            else { throw ProjectExportError.tooLarge }
            files[path] = data
            remaining -= data.count
        }
        for item in packages {
            try Task.checkCancellation()
            let (manifest, paths) = try generate(item)
            try store(manifest, at: item.prefix + "Package.swift")
            for path in paths.sorted() {
                let parts = try ProjectExport.components(path)
                guard parts.allSatisfy({
                    let component = $0.lowercased()
                    return !component.hasPrefix(".") && component != "package.swift"
                        && !component.hasPrefix("package@swift-") && component != "package.resolved"
                }), packages.count == 1 || item.number != 0 || parts[0].lowercased() != Self.staging.lowercased()
                else { throw ProjectExportError.unsafePath }
                let data = try ProjectExport.read(path, in: item.folder.directory, limit: remaining)
                try store(data, at: item.prefix + path)
            }
        }
        for item in packages {
            guard try ProjectExport.read("Package.swift", in: item.folder.directory, limit: 65_536)
                    == item.folder.manifestBytes else { throw Issue.changed }
        }
        return files
    }

    /// Every path in a local package declaration is generated from a
    /// bounded index. SwiftPM never receives the original dependency path.
    private func generate(_ item: Package) throws -> (Data, Set<String>) {
        let candidates = item.folder.paths + item.inventory.resourcePaths
        var selected = Set<String>()
        var targets = [(String, PackageSummary.Target)]()
        for name in item.targets.sorted() {
            try Task.checkCancellation()
            guard let target = item.summary.targets[name] else { throw Issue.unsupported }
            let sources = item.folder.paths.filter { $0 != "Package.swift" && target.contains($0) }
            guard !sources.isEmpty else { throw Issue.missing(name) }
            selected.formUnion(sources)
            for entry in target.resources {
                let path = target.path == "." ? entry : target.path + "/" + entry
                let matching = candidates.filter { $0 == path || $0.hasPrefix(path + "/") }
                guard !matching.isEmpty else { throw Issue.missing(path) }
                selected.formUnion(matching)
            }
            targets.append((name, target))
        }

        var declarations = [String]()
        for (name, target) in targets {
            var links = target.dependencies.map { String(reflecting: $0) }
            for key in target.productsByPackage.keys.sorted() {
                let package = item.locals[key.lowercased()].map { packages[$0].name } ?? key
                for module in target.productsByPackage[key] ?? [] {
                    links.append(".product(name: \"\(module)\", package: \"\(package)\")")
                }
            }
            var args = ["name: \"\(name)\"", "dependencies: [\(links.joined(separator: ", "))]",
                        "path: \"\(target.path)\""]
            let prefix = target.path == "." ? "" : target.path + "/"
            var exclude = target.exclude.filter { item in
                let entry = prefix + item
                return selected.contains(entry) || selected.contains { $0.hasPrefix(entry + "/") }
            }
            if target.path == "." && item.number == 0 && packages.count > 1 { exclude.append(Self.staging) }
            if !exclude.isEmpty { args.append("exclude: \(exclude)") }
            if let paths = target.sources { args.append("sources: \(paths)") }
            if !target.resources.isEmpty {
                let resources = target.resources.map { entry in
                    let action = target.copiedResources.contains(entry) ? "copy" : "process"
                    return ".\(action)(\"\(entry)\")"
                }
                args.append("resources: [\(resources.joined(separator: ", "))]")
            }
            let kind = target.kind == .macro ? "macro" : target.kind == .executable ? "executableTarget" : "target"
            declarations.append(".\(kind)(\(args.joined(separator: ", ")))")
        }
        let products = item.summary.products.filter { item.products.contains($0.name) }.map {
            ".\($0.kind.rawValue)(name: \"\($0.name)\", targets: \($0.targets))"
        }
        var dependencies = item.remotes.values.sorted()
        for number in Set(item.locals.values).sorted() {
            let base = item.number == 0 ? Self.staging : ".."
            dependencies.append(".package(path: \"\(base)/\(packages[number].name)\")")
        }
        let minimums = item.summary.deploymentPlatforms
        let platforms = minimums.isEmpty ? "" : "platforms: [\(minimums.joined(separator: ", "))],\n    "
        let manifest = """
        // swift-tools-version: 6.2
        import PackageDescription
        \(item.usesMacros ? "import CompilerPluginSupport\n" : "")let package = Package(
            name: "\(item.name)",
            \(platforms)products: [\(products.joined(separator: ", "))],
            dependencies: [\(dependencies.joined(separator: ", "))],
            targets: [\(declarations.joined(separator: ",\n              "))]
        )
        """
        let data = Data(manifest.utf8)
        guard PackageSummary(source: data) != nil else { throw Issue.unsupported }
        return (data, selected)
    }

    private static func validRelease(_ url: String, _ version: String) -> Bool {
        guard url.hasPrefix("https://github.com/") else { return false }
        let parts = url.dropFirst("https://github.com/".count).split(separator: "/", omittingEmptySubsequences: false)
        let numbers = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            !part.isEmpty && !part.hasPrefix(".") && !part.hasPrefix("-") && !part.contains(":")
        } && numbers.count == 3 && numbers.allSatisfy { part in
            guard let value = UInt(part) else { return false }
            return String(value) == part
        }
    }
}
#endif
