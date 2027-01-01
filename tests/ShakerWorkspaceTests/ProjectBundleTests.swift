import Foundation
import ShakerWorkspace
import Testing

@Test func templateVersionAgreesWithTheAppStampAndModuleLine() throws {
    let environment = ProcessInfo.processInfo.environment
    let root: URL
    if let runfiles = environment["TEST_SRCDIR"], let workspace = environment["TEST_WORKSPACE"] {
        root = URL(fileURLWithPath: runfiles).appendingPathComponent(workspace)
    } else {
        root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }
    let page = try String(contentsOf: root.appendingPathComponent("web/shaker_web_application/index.html"), encoding: .utf8)
    let module = try String(contentsOf: root.appendingPathComponent("MODULE.bazel"), encoding: .utf8)
    let version = ProjectTemplate.buildVersion
    let components = version.split(separator: ".")
    try #require(components.count == 3 && components.allSatisfy { UInt($0) != nil })
    let line = components.prefix(2).joined(separator: ".") + ".0"
    #expect(page.contains(#"<meta name="isomer-version" content="\#(version)">"#))
    #expect(module.contains("name = \"shaker\",\n    version = \"\(line)\""))
}

private func inProjects(_ work: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    try work(root)
}

@Test func projectTemplatesAreRealPackages() throws {
    try inProjects { root in
        for kind in ProjectTemplate.allCases {
            for suffix in ["", ".shaker"] {
                let file = root.appendingPathComponent(kind.rawValue + suffix, isDirectory: true)
                _ = try kind.create(at: file)
                let folder = try #require(try SwiftPackageFolder(opening: file, includingResources: true))
                #expect(folder.summary?.name == kind.rawValue)
                #expect(folder.paths.contains("Editor.swift"))
                #expect(folder.paths.first == "Package.swift")
                let summary = try #require(folder.summary)
                for library in summary.libraries.keys {
                    let requiresSwiftPM = [.workshop, .album, .albumWithSource, .deck, .document, .spreadsheet].contains(kind)
                    #expect(summary.canBuildEmbeddedLibrary(library) == !requiresSwiftPM)
                }
                #expect(throws: (any Error).self) { try kind.create(at: file) }
                if [.workshop, .album, .albumWithSource, .deck, .document, .spreadsheet].contains(kind) {
                    let manifest = try String(contentsOf: file.appendingPathComponent("Package.swift"), encoding: .utf8)
                    let version = ProjectTemplate.buildVersion
                    let rule = version.hasSuffix(".0") ? "from" : "exact"
                    #expect(manifest.contains(#".package(url: "https://github.com/AttilaTheFun/shaker.git", \#(rule): "\#(version)")"#))
                    #expect(!manifest.contains(".package(path:"))
                }
                if kind == .album || kind == .albumWithSource {
                    #expect(folder.summary?.products.map(\.name) == ["CreativeAlbum"])
                    #expect(Set(folder.inventory?.resourcePaths ?? []) ==
                            ["Resources/CreativeAlbum/Chime.wav", "Resources/CreativeAlbum/Daybreak.bmp"])
                    let content = try ProjectContent.read(folder)
                    #expect(content.configuration.allowsSource == (kind == .albumWithSource))
                    #expect(content.items.contains { $0.name == "Sun Ring" })
                }
                if kind == .deck {
                    #expect(folder.summary?.products.map(\.name) == ["Slides"])
                    let content = try ProjectContent.read(folder)
                    #expect(!content.configuration.allowsSource)
                    let presentation = try #require(content.items.first { $0.name == "Presentation" })
                    #expect(content.media(presentation) == .deck(.starter))
                    #expect(ProjectMediaCreation.locations(in: folder).map(\.target) == ["Slides"])
                }
                if kind == .toolkit {
                    #expect(folder.summary?.products.map(\.name) == ["MyApp", "MyCLI", "ProjectLibrary"])
                    #expect(folder.paths(forProduct: "MyCLI") == ["Package.swift", "Sources/MyCLI/main.swift", "Sources/ProjectLibrary/Greeting.swift"])
                    #expect(folder.inventory?.resourcePaths == ["Resources/ProjectLibrary/Message.txt"])
                }
            }
        }
        #expect(throws: (any Error).self) { try ProjectTemplate.app.files(named: "a\"b") }
    }
}

@Test func examplesInstallOnlyOnceAndCanBeRestored() throws {
    try inProjects { root in
        let contents = try ProjectTemplate.toolkit.files(named: "Examples")
        let zip = try ProjectExport.zip(contents)
        #expect(try ProjectBundle.files(in: zip) == contents)
        let first = try #require(try ProjectBundle.installOnce(in: root) { zip })
        let edit = first.appendingPathComponent("Editor.swift")
        try Data("custom".utf8).write(to: edit)
        let open = try ProjectBundle.installOnce(in: root) { throw ProjectError.missing }
        #expect(first == open)
        #expect(try String(contentsOf: edit, encoding: .utf8) == "custom")
        try FileManager.default.moveItem(at: first, to: root.appendingPathComponent("Moved"))
        #expect(try ProjectBundle.installOnce(in: root) { zip } == nil)
        let restored = try ProjectBundle.installOnce(in: root, restoring: true) { zip }
        #expect(restored == first)
        #expect(try String(contentsOf: edit, encoding: .utf8) == ProjectTemplate.editor)
        #expect(try String(contentsOf: root.appendingPathComponent("Moved/Editor.swift"), encoding: .utf8) == "custom")
    }
}

@Test func malformedArchivesDoNotLeaveAPartialPackage() throws {
    try inProjects { root in
        let files = try ProjectTemplate.app.files(named: "Draft")
        let zip = try ProjectExport.zip(files)
        for i in [0, 8, 17, 21, 25, 26, zip.count / 2, zip.count - 5, zip.count - 1] {
            var bad = zip
            bad[i] ^= 0xff
            #expect(throws: (any Error).self) { try ProjectBundle.installOnce(in: root) { bad } }
        }
        #expect(throws: (any Error).self) { try ProjectBundle.files(in: Data(zip.dropLast())) }
        var changed = files
        changed["../elsewhere.swift"] = Data()
        #expect(throws: (any Error).self) { try ProjectBundle.create(at: root.appendingPathComponent("Unsafe"), files: changed) }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Unsafe").path))
        #expect(try ProjectBundle.installOnce(in: root) { zip } != nil)
    }
}
