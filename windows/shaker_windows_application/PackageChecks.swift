import Foundation
import ShakerWorkspace

/// Shared between the host tests and the console smoke on a real Windows
/// filesystem. Only run against a fresh install in a disposable profile.
enum PackageChecks {
    enum Failure: Error {
        case products, opening(String), preview(String), studio(String), unchanged, stale, selection
    }

    static func plans(_ folder: SwiftPackageFolder) throws {
        let names = ["2048", "DatePlanner", "FallingVase", "HackerNews", "LivingRoom", "LivingTypography",
                     "MapExplorer", "MemeCreator", "PocketWatch", "Pokedex", "Slalom"]
        guard let summary = folder.summary, summary.products.map(\.name) == names,
              summary.preferredProduct("") == "2048" else { throw Failure.products }
        for name in names {
            guard let target = summary.executableTargets[name], let path = folder.openingSource(for: name),
                  path == "Sources/\(target)/App.swift" else { throw Failure.opening(name) }
            let file = try folder.open(path)
            let program = try ProjectProgram(package: folder, product: name, file: file)
            guard try program.output() == .application, program.entryModule == target,
                  Set(program.sources.keys) == Set(summary.sourcePaths(for: name, in: folder.paths))
            else { throw Failure.opening(name) }
            let preview = try ProjectProgram(package: folder, previewing: path, file: file)
            guard try preview.previewSources(index: 0).keys.contains(path) else { throw Failure.preview(name) }
            print("PASS \(name) Run and Preview plans")
        }
    }

    static func save(_ folder: SwiftPackageFolder) throws -> (path: String, data: Data) {
        let content = try ProjectContent.read(folder)
        for name in ["Pocket Watch", "Living Room"] {
            guard let item = content.gallery.first(where: { $0.primary.name == name })?.primary,
                  let scene = try content.studioWithContext(item, in: folder),
                  scene.companion?.instances.isEmpty == false,
                  let source = content.sources[item.path] else { throw Failure.studio(name) }
            print("PASS \(name) saved pose")
            guard name == "Living Room" else { continue }
            let plan = try ProjectProgram(package: folder, product: "LivingRoom", file: nil)
            try plan.validate()
            let replacement = try scene.setting("height", to: 0.23).replacing(in: source)
            guard replacement != source else { throw Failure.unchanged }
            var opened = try folder.open(item.path)
            opened.draft = Data(replacement.utf8)
            try opened.save()
            do {
                try plan.validate()
                throw Failure.stale
            } catch ProjectProgram.Issue.changed {}
            let updated = try ProjectProgram(package: folder, product: "LivingRoom", file: opened)
            guard updated.sources[item.path] == opened.draft else { throw Failure.stale }
            return (item.path, opened.draft)
        }
        throw Failure.studio("Living Room")
    }

    static func toolkit(_ project: SwiftPackageFolder) throws {
        let library = try ProjectProgram(package: project, building: "ProjectLibrary")
        let command = try ProjectProgram(package: project, product: "MyCLI", file: nil)
        let gui = try ProjectProgram(package: project, product: "MyApp", file: nil)
        guard try library.output() == .library, try gui.output() == .application,
              try command.output() == .command(main: "Sources/MyCLI/main.swift"),
              command.commandResources.contains(where: { $0["ProjectLibrary/Message.txt"] == Data("Hello".utf8) })
        else { throw Failure.selection }
    }
}
