import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension ProjectExport {
    /// Use the package's checked index. No dependency traversal, manifest
    /// evaluation, adjacent checkouts or files hidden from the outline.
    public static func sourceZIP(_ package: SwiftPackageFolder) throws -> Data {
        guard package.unsavedCount == 0 else { throw ProjectExportError.changed }
        guard let scan = try SwiftPackageFolder(opening: package.directory, includingResources: true)
        else { throw ProjectExportError.changed }
        guard let inventory = scan.inventory, inventory.omission == nil else { throw ProjectExportError.tooLarge }
        let paths = scan.paths.filter { !excluded($0) } + inventory.resourcePaths.filter { resource($0, website: false) }
        let data = try archive(paths: paths) { path, available in
            try read(path, in: scan.directory, limit: available)
        }
        try scan.directory.check()
        return data
    }

    /// A remix must account for every indexed Swift file, even those
    /// outside the executable or added since opening the package.
    public static func savedSwiftSources(in package: SwiftPackageFolder, editor: ProjectFile,
                                         text: String) throws -> [String: Data] {
        guard package.unsavedCount == 0, !editor.hasUnsavedChanges,
              editor.packageDirectory?.identity == package.directory.identity,
              editor.savedPlayerSource(matching: text) != nil else { throw ProjectProgram.Issue.changed }
        let scan = try package.refreshed(includingResources: false)
        guard scan.paths.count <= 256 else { throw ProjectProgram.Issue.tooLarge }
        var sources = [String: Data]()
        var remaining = 4 * 1_024 * 1_024
        var found = false
        for path in scan.paths {
            let bytes: Data
            do { bytes = try read(path, in: scan.directory, limit: remaining) }
            catch ProjectExportError.tooLarge { throw ProjectProgram.Issue.tooLarge }
            if editor.file == scan.root.appendingPathComponent(path) {
                guard editor.original == bytes else { throw ProjectProgram.Issue.changed }
                found = true
            }
            sources[path] = bytes
            remaining -= bytes.count
        }
        guard found else { throw ProjectProgram.Issue.changed }
        return sources
    }

    /// A single-file selection never authorizes reading sibling files.
    public static func sourceZIP(_ project: ProjectFile) throws -> Data {
        guard !project.hasUnsavedChanges else { throw ProjectExportError.changed }
        return try zip([project.file.lastPathComponent: saved(project)])
    }

    static func saved(_ project: ProjectFile) throws -> Data {
        var copy = project
        let info = try FileManager.default.attributesOfItem(atPath: project.file.path)
        guard (info[.referenceCount] as? NSNumber)?.intValue == 1 else { throw ProjectExportError.unsafePath }
        guard try !copy.refresh() else { throw ProjectExportError.changed }
        return copy.original
    }

    public static func model(_ path: String, in package: SwiftPackageFolder) throws -> Data {
        guard ["glb", "stl", "shaker"].contains((path as NSString).pathExtension.lowercased()),
              package.inventory?.resourcePaths.contains(path) == true else { throw ProjectExportError.unsafePath }
        return try read(path, in: package.directory, limit: 64 * 1_024 * 1_024)
    }

    /// The user explicitly picked an already-built static site. Keep its
    /// relative paths, so it can be deployed at the host root or a prefix.
    public static func website(at selection: URL) throws -> [String: Data] {
        guard let root = try PackageDirectory(opening: selection) else { throw ProjectExportError.incompleteWebsite }
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.url.appendingPathComponent("index.html").path),
              !fm.fileExists(atPath: root.url.appendingPathComponent("Package.swift").path) else {
            throw ProjectExportError.incompleteWebsite
        }
        var count = 0, available = limit
        var files: [String: Data] = [:]
        var failure: Error?
        guard let children = fm.enumerator(at: root.url, includingPropertiesForKeys: [], options: [.skipsHiddenFiles],
                                           errorHandler: { _, error in failure = error; return false }) else {
            throw ProjectExportError.incompleteWebsite
        }
        let prefix = root.url.path + "/"
        for case let file as URL in children {
            try Task.checkCancellation()
            count += 1
            guard count <= PackageInventory.entryLimit else { throw ProjectExportError.tooLarge }
            // macOS can enumerate /tmp and /var with a /private prefix.
            // Derive a relative name only. The checked directory and its
            // descriptor-relative reads remain the authority for all data.
            var spelling = file.path.utf8[...]
            #if canImport(Darwin)
            if (prefix.hasPrefix("/tmp/") || prefix.hasPrefix("/var/")),
               spelling.starts(with: "/private/".utf8) {
                spelling = spelling.dropFirst("/private".utf8.count)
            }
            #endif
            guard spelling.starts(with: prefix.utf8) else { throw ProjectExportError.unsafePath }
            let path = String(decoding: spelling.dropFirst(prefix.utf8.count), as: UTF8.self)
            let attr = try fm.attributesOfItem(atPath: file.path)
            let kind = attr[.type] as? FileAttributeType
            if kind == .typeDirectory {
                if excluded(path) { children.skipDescendants() }
            } else if kind == .typeRegular, resource(path, website: true) {
                guard files[path] == nil else { throw ProjectExportError.unsafePath }
                let data = try read(path, in: root, limit: available)
                files[path] = data
                available -= data.count
            }
        }
        if let failure { throw failure }
        try root.check()
        guard files["index.html"]?.isEmpty == false else { throw ProjectExportError.incompleteWebsite }
        return files
    }

    /// The Mac host may return the *entire* app Resources directory. Match
    /// shaker_site in apple/shaker_ios_application/BUILD.bazel explicitly.
    public static func website(runtime: URL, wasm: Data) throws -> [String: Data] {
        guard let root = try PackageDirectory(opening: runtime), wasm.starts(with: [0, 97, 115, 109, 1, 0, 0, 0]),
              wasm.count > 8, wasm.count < limit else { throw ProjectExportError.incompleteWebsite }
        try checkWebsiteModule(wasm)
        let scripts = ["dom_renderer", "dom_core", "render_style", "flat_tree", "symbols", "imported_files",
                       "file_system", "network", "haptics", "map_surface", "raster"]
        let paths = ["index.html", "page_dependencies.js", "hot_host.js", "swift_ffi_runtime.js", "app_bridge.js"]
            + scripts.map { "runtime/" + $0 + ".js" }
        var files = ["app.wasm": wasm]
        var available = limit - wasm.count
        for path in paths {
            let data = try read(path, in: root, limit: available)
            guard !data.isEmpty else { throw ProjectExportError.incompleteWebsite }
            files[path] = data
            available -= data.count
        }
        return files
    }

    private static func excluded(_ path: String) -> Bool {
        path.lowercased().split(separator: "/").contains { part in
            part.hasPrefix(".") || part.hasPrefix("bazel-") || part.hasSuffix(".app")
                || part.hasSuffix(".framework") || part.hasSuffix(".sdk") || part.hasSuffix(".xcframework")
                || ["xcuserdata", "node_modules", "deriveddata", "pods", "carthage", "keychains"].contains(part)
        }
    }

    private static let assets: Set<String> = [
        "png", "jpg", "jpeg", "webp", "avif", "gif", "ico", "svg", "heic", "json", "xml", "csv", "txt", "md",
        "mp3", "mp4", "m4a", "wav", "ogg", "webm", "mov", "flac", "glb", "gltf", "obj", "stl", "mtl", "usdz",
        "ttf", "otf", "woff", "woff2", "wgsl", "html", "js", "mjs", "css", "webmanifest",
    ]

    private static func resource(_ path: String, website: Bool) -> Bool {
        guard !excluded(path) else { return false }
        let leaf = (path as NSString).lastPathComponent.lowercased()
        let ext = (leaf as NSString).pathExtension
        if ["license", "notice", "readme"].contains(leaf) { return true }
        if website { return assets.contains(ext) || ["wasm", "bin", "data", "br", "gz", "map"].contains(ext) }
        if path.lowercased().split(separator: "/").contains(where: { ["dist", "out", "build", "products"].contains($0) }) {
            return false
        }
        return assets.contains(ext) || ["bmp", "c", "h", "m", "mm", "cpp", "hpp", "modulemap", "metal", "xcstrings",
                                        "strings", "stringsdict", "shaker", "storyboard", "xib"].contains(ext)
            || leaf == "package.resolved"
    }

    /// Read one explicitly selected UTF-8 Swift source from a granted directory.
    /// Reject manifests, links and non-regular files. No sibling is enumerated.
    public static func swiftSource(_ path: String, in root: PackageDirectory, limit: Int) throws -> String {
        let name = (path as NSString).lastPathComponent.lowercased()
        guard name.hasSuffix(".swift"), name != "package.swift", !name.hasPrefix("package@"),
              limit >= 0, limit <= 4 * 1024 * 1024 else { throw ProjectExportError.unsafePath }
        let data = try read(path, in: root, limit: limit)
        guard let text = String(data: data, encoding: .utf8) else { throw ProjectError.invalidText }
        return text
    }

    /// Pin each path component while descending. Reject alternate hard
    /// links, symlinks and devices, including replacements after indexing.
    static func read(_ path: String, in root: PackageDirectory, limit: Int) throws -> Data {
        let parts = try components(path)
        try root.check()
        #if canImport(Darwin) || canImport(Glibc)
        let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
        var fd = open(root.url.path, flags | O_DIRECTORY)
        guard fd >= 0 else { throw ProjectExportError.unsafePath }
        defer { close(fd) }
        try root.check()
        for (i, name) in parts.enumerated() {
            let next = openat(fd, name, flags | (i + 1 == parts.count ? 0 : O_DIRECTORY))
            guard next >= 0 else { throw ProjectExportError.unsafePath }
            close(fd)
            fd = next
        }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), before.st_nlink == 1
        else { throw ProjectExportError.unsafePath }
        guard before.st_size >= 0, before.st_size <= limit else { throw ProjectExportError.tooLarge }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        #else
        let url = root.url.appendingPathComponent(parts.joined(separator: "/"))
        guard url.path.utf8.elementsEqual(url.resolvingSymlinksInPath().path.utf8),
              try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
        else { throw ProjectExportError.unsafePath }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        #endif
        var data = Data()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= limit - data.count else { throw ProjectExportError.tooLarge }
            data.append(chunk)
        }
        #if canImport(Darwin) || canImport(Glibc)
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == data.count, after.st_size == data.count,
              after.st_nlink == 1 else { throw ProjectExportError.changed }
        #endif
        try root.check()
        return data
    }
}
