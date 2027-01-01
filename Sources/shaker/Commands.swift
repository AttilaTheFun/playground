import ArgumentParser
import Destruction
import Foundation
import Physics
import ShakerAutomation
import ShakerDocument
import ShakerGLTF
import ShakerGeometry
import ShakerOffline
import ShakerRendering
import ShakerScene
import ShakerWorkspace

@main
enum ShakerMain {
    static func main() async {
        var arguments = Array(CommandLine.arguments.dropFirst())
        if let first = arguments.first, first == "-d" || first == "--daemon" {
            arguments.insert("mcp", at: 0)
        }
        await Shaker.main(arguments)
    }
}

struct Shaker: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shaker",
        abstract: "Build Swift editors, author scenes and render without a window.",
        subcommands: [
            MCP.self, MCPPreview.self, GameWorker.self, RunGame.self, Link.self, BuildEditor.self, BuildTool.self,
            ToolsCommand.self, Project.self, Create.self, ImportModel.self, CatalogCommand.self, Place.self, Restyle.self, Validate.self, Inspect.self,
            EditScene.self, Shoot.self, Simulate.self, Render.self,
            SequenceCommand.self, Export.self, Website.self, GameWebsite.self, Environment.self,
        ])
}

private func report(_ value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

private func read(_ path: String) throws -> Data {
    let file = path == "-" ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { if path != "-" { try? file.close() } }
    let limit = 64 * 1024 * 1024
    var data = Data()
    while let part = try file.read(upToCount: 1_048_576), !part.isEmpty {
        guard data.count + part.count <= limit else { throw SceneError.budgetExceeded }
        data.append(part)
    }
    return data
}

private struct Project: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Identify the selected project and enclosing Git checkout.")
    @Argument(help: "Project file or directory.") var path: String = "."
    @Option(help: "Limit swiftFiles to a product, its local dependencies and Package.swift.") var product: String?
    func run() throws {
        let url = URL(fileURLWithPath: path)
        struct Info: Encodable {
            var file: String
            var directory: String
            var kind: String
            var repository: String?
            var product: String? = nil
            var swiftFiles: [String]? = nil
            var manifest: PackageSummary? = nil
            var manifestNotice: String? = nil
        }
        if let package = try SwiftPackageFolder(opening: url) {
            var paths = package.paths
            if let product {
                guard package.summary != nil else { throw ValidationError(SwiftPackageFolder.unsupportedManifest) }
                guard let matches = package.paths(forProduct: product) else {
                    throw ValidationError("Unknown package product: " + product)
                }
                paths = matches
            }
            try report(Info(file: package.root.appendingPathComponent("Package.swift").path,
                            directory: package.root.path, kind: "swift-package",
                            repository: package.repository?.path, product: product, swiftFiles: paths,
                            manifest: package.summary,
                            manifestNotice: package.summary == nil ? SwiftPackageFolder.unsupportedManifest : nil))
            return
        }
        guard product == nil else { throw ValidationError("--product requires a Swift package directory.") }
        let project = try ProjectFile(opening: url)
        try report(Info(file: project.file.path, directory: project.root.path,
                        kind: project.isSwift ? "swift" : "shaker", repository: project.repository?.path))
    }
}

private struct Source: ParsableArguments {
    @Argument(help: "Document path, or - for standard input.") var input: String
    func open() throws -> Document {
        var directory: ObjCBool = false
        if input == "-" || !FileManager.default.fileExists(atPath: input, isDirectory: &directory) || !directory.boolValue {
            return try Document.read(read(input))
        }
        let project = try ProjectFile(opening: URL(fileURLWithPath: input), sceneOnly: true)
        return try Document.read(project.original)
    }
}

private struct Destination: ParsableArguments {
    @Option(name: .shortAndLong, help: "File to write.") var output: String
    @Flag(help: "Replace an existing output file.") var overwrite = false

    func save(_ data: Data, name: String? = nil) throws {
        let url = URL(fileURLWithPath: name ?? output)
        if overwrite {
            try data.write(to: url, options: .atomic)
        } else {
            try data.write(to: url, options: .withoutOverwriting)
        }
    }
    func write(_ data: Data) throws {
        try save(data)
        try report(["output": output])
    }
}

private struct Create: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Create a new scene from a built-in template.")
    @Argument(
        help: ArgumentHelp("Available scenes: " + Template.allCases.map { $0.rawValue }.joined(separator: ", ")))
    var template: String
    @OptionGroup var destination: Destination
    func run() throws {
        guard let preset = Template(rawValue: template) else {
            throw ValidationError("Unknown template: " + template)
        }
        try destination.write(preset.document().encoded())
    }
}

private struct Environment: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Embed HDR lighting in a scene or remove it.")
    @OptionGroup var source: Source
    @OptionGroup var destination: Destination
    @Option(help: "A 2:1 Radiance .hdr file, softboxes, or none.") var map: String
    @Option(help: "Turn the panorama around Y, in degrees.") var yaw: Float = 0
    @Option(help: "Linear brightness multiplier.") var intensity: Float = 1

    func run() throws {
        var document = try source.open()
        let angle = yaw * .pi / 180
        switch map {
        case "none": document.scene.environment = nil
        case "softboxes": document.scene.environment = try .softboxes(yaw: angle, intensity: intensity)
        default:
            guard source.input != "-" || map != "-" else { throw ValidationError("Only one input may use stdin.") }
            document.scene.environment = try EnvironmentMap(hdr: read(map), yaw: angle, intensity: intensity)
        }
        try destination.write(document.encoded())
    }
}

private struct Validate: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check a document and resolve its mesh topology.")
    @OptionGroup var source: Source
    @Flag(help: "Require closed, consistently oriented meshes.") var closed = false
    func run() throws {
        let document = try source.open()
        let frame = try Frame(document.scene)
        if closed {
            let result = try Inspection(document.scene, geometry: true)
            let failed = result.items.filter { $0.localMesh?.closedAndOriented == false }.map { $0.path }
            if !failed.isEmpty {
                throw ValidationError("Open or misoriented meshes: " + failed.joined(separator: ", "))
            }
        }
        try report([
            "version": document.version, "visibleMeshes": frame.objects.count, "triangles": frame.triangleCount,
        ])
    }
}

private struct Inspect: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List object paths, transforms, fields, component types and mesh statistics as JSON.")
    @OptionGroup var source: Source
    @Option(help: "Only inspect this object path.") var path: String?
    @Option(help: "Animation time in seconds.") var time: Float = 0
    @Flag(help: "Include local area, volume and welded edge counts.") var geometry = false
    func run() throws {
        try report(Inspection(source.open().pose(at: time), path: path, geometry: geometry))
    }
}

private struct EditScene: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "edit", abstract: "Apply an ordered JSON edit batch as a single transaction.")
    @OptionGroup var source: Source
    @Option(help: "File with an array of Edit values, or - to read from standard input.") var edits: String
    @Option(name: .shortAndLong, help: "Save the result to a new file.") var output: String?
    @Flag(help: "Replace an existing output file.") var overwrite = false
    @Flag(help: "Save back to the selected project if unchanged on disk.") var inPlace = false
    func run() throws {
        guard source.input != "-" || edits != "-" else { throw ValidationError("Only one input may use stdin.") }
        guard inPlace != (output != nil), !inPlace || (!overwrite && source.input != "-") else {
            throw ValidationError("Use -o FILE or --in-place with a local project. Only -o accepts --overwrite.")
        }
        let project = try inPlace ? ProjectFile(opening: URL(fileURLWithPath: source.input), sceneOnly: true) : nil
        var editor = try Editor(project.map { try Document.read($0.original) } ?? source.open())
        let batch = try JSONDecoder().decode([Edit].self, from: read(edits))
        guard !batch.isEmpty else { throw ValidationError("The batch is empty.") }
        for edit in batch {
            if case .set(let path, let field, _) = edit, field.hasPrefix("geometry."),
                case .vase(let vase) = editor.document.scene.node(at: path)?.geometry, vase.samples != nil
            {
                throw ValidationError("Cannot re-evaluate a saved profile without its compiler.")
            }
        }
        try editor.apply(batch)
        let data = try editor.document.encoded()
        if var selected = project {
            selected.draft = data
            try selected.save()
            try report(["output": selected.file.path])
        } else if let output {
            var destination = Destination()
            destination.output = output
            destination.overwrite = overwrite
            try destination.write(data)
        }
    }
}

private struct Shoot: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Add a brass ball aimed from the document camera at a world point.")
    @OptionGroup var source: Source
    @Option(help: "World-space target in metres, x,y,z.") var target: String
    @Option(help: "Launch tick at 120 Hz.") var tick: Int = 0
    @Option(help: "Mass in kilograms.") var mass: Float = 0.04
    @Option(help: "Nominal speed in metres per second.") var speed: Float = 8
    @OptionGroup var destination: Destination
    func run() throws {
        var doc = try source.open()
        guard doc.animation == nil else { throw ValidationError("Use a physics scene without a keyframed clip.") }
        let xyz = target.split(separator: ",", omittingEmptySubsequences: false)
        guard xyz.count == 3, let x = Float(xyz[0]), let y = Float(xyz[1]), let z = Float(xyz[2])
        else { throw ValidationError("Supply --target x,y,z.") }
        let shot = try Shot.ball(
            in: doc.scene, from: doc.scene.camera, at: [x, y, z], tick: tick, mass: mass, speed: speed)
        try Edit.add(parent: nil, node: shot).apply(to: &doc)
        try destination.save(doc.encoded())
        try report(["output": destination.output, "path": shot.id])
    }
}

private struct Simulate: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Save a simulated pose and emit impact events as JSON.")
    @OptionGroup var source: Source
    @Option(help: "Steps at 120 Hz.") var steps: Int = 120
    @Option(help: "Root body to push.") var push: String?
    @Option(help: "Impulse in newton-seconds, x,y,z. Defaults to 1.25,0,0 with --push.") var impulse: String?
    @OptionGroup var destination: Destination
    func run() throws {
        let doc = try source.open()
        var v = Vector3(1.25, 0, 0)
        if let impulse {
            let xyz = impulse.split(separator: ",", omittingEmptySubsequences: false)
            guard push != nil, xyz.count == 3, let x = Float(xyz[0]), let y = Float(xyz[1]), let z = Float(xyz[2])
            else {
                throw ValidationError("Use --push BODY with --impulse x,y,z.")
            }
            v = [x, y, z]
        }
        let result = try Simulation(doc.scene, steps: steps, push: push, impulse: v)
        try destination.save(Document(result.scene, sources: doc.sources).encoded())
        try report(result.events)
    }
}

private struct Quality: ParsableArguments {
    @Option var width: Int = 960
    @Option var height: Int = 640
    @Option var samples: Int = 4
    @Option var bounces: Int = 0
    @Option var exposure: Float = 1
    @Option var workers: Int = 4
    @Flag(
        help: "Trace GGX reflections and sample emissive mesh lights. Use --bounces 2 or more for indirect light.")
    var pathTrace = false

    var options: RenderOptions {
        RenderOptions(
            width: width, height: height, samples: samples, bounces: bounces, exposure: exposure, workers: workers,
            pathTrace: pathTrace)
    }
}

private struct SequenceCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sequence",
        abstract: "Render a clip to numbered PNGs. Use --first and --frames for a partial render.")
    @OptionGroup var source: Source
    @OptionGroup var quality: Quality
    @OptionGroup var destination: Destination
    @Option(help: "Frames per second, from 1 to 240.") var fps: Float = 30
    @Option(help: "Zero-based first frame.") var first: Int = 0
    @Option(help: "Number of frames to render. Defaults to the rest of the clip.") var frames: Int?

    func run() async throws {
        let job = try FrameSequence(source.open(), fps: fps, first: first, count: frames, options: quality.options)
        let stem = URL(fileURLWithPath: destination.output).deletingPathExtension().path
        @Sendable func file(_ i: Int) -> String { stem + "-" + String(String(1_000_000 + i).suffix(6)) + ".png" }
        if !destination.overwrite,
            let existing = job.frames.first(where: { FileManager.default.fileExists(atPath: file($0)) })
        {
            throw ValidationError("File exists: " + file(existing))
        }
        let overwrite = destination.overwrite
        try await job.render { index, image in
            try image.png().write(
                to: URL(fileURLWithPath: file(index)), options: overwrite ? .atomic : .withoutOverwriting)
        }
        struct Result: Encodable {
            let first: String
            let last: String
            let frames: Int
            let fps: Float
        }
        try report(
            Result(first: file(first), last: file(job.frames.upperBound - 1), frames: job.frames.count, fps: fps))
    }
}

private struct Render: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Render a PNG or a set of evenly spaced turntable views.")
    @OptionGroup var source: Source
    @Option(help: "Animation time in seconds.") var time: Float = 0
    @Option(help: "Frame this object or subtree.") var focus: String?
    @Flag(help: "Render the focused subtree alone under the scene lights.") var isolate = false
    @Option(help: "Horizontal camera angles, 1 to 360.") var angles: Int = 1
    @OptionGroup var quality: Quality
    @OptionGroup var destination: Destination
    func run() async throws {
        guard (1...360).contains(angles) else { throw ValidationError("Angles must be in 1...360.") }
        let preview = try Preview(
            source.open().pose(at: time), focus: focus, isolate: isolate, options: quality.options)
        let stem = URL(fileURLWithPath: destination.output).deletingPathExtension().path
        let outputs = (0..<angles).map { i in
            angles == 1 ? destination.output : stem + "-" + String(String(1000 + i).suffix(3)) + ".png"
        }
        if !destination.overwrite,
            let existing = outputs.first(where: { FileManager.default.fileExists(atPath: $0) })
        {
            throw ValidationError("File exists: " + existing)
        }
        for (i, name) in outputs.enumerated() {
            let image = try await preview.render(angle: 2 * .pi * Float(i) / Float(angles))
            try destination.save(image.png(), name: name)
        }
        try report(["images": outputs])
    }
}

private struct Export: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Export binary glTF with local transform animation, or one pose.")
    @OptionGroup var source: Source
    @Option(help: "Bake a still at this time instead of exporting a clip.") var time: Float?
    @Option(help: "Bake this many physics ticks at 120 Hz, including appearing and disappearing bodies.")
    var physicsSteps: Int?
    @Option(help: "Apply a 1.25 N·s push along X to this body before baking.") var push: String?
    @Flag(help: "Omit the perspective camera.") var noCamera = false
    @OptionGroup var destination: Destination
    func run() throws {
        let document = try source.open()
        if let physicsSteps {
            guard document.animation == nil, time == nil else {
                throw ValidationError("Physics baking requires a scene without a clip or --time.")
            }
            var world = try PhysicsWorld(document.scene, systems: [FractureSystem()])
            if let push { try world.applyImpulse([1.25, 0, 0], to: push) }
            let initial = world.scene
            let bytes = try GLTF.baked(initial, steps: physicsSteps, includeCamera: !noCamera) {
                try world.step()
                return world.scene
            }
            try destination.write(bytes)
            return
        }
        guard push == nil else { throw ValidationError("Use --push with --physics-steps.") }
        let scene = try time.map { try document.pose(at: $0) } ?? document.scene
        try destination.write(
            GLTF.binary(scene, animation: time == nil ? document.animation : nil, includeCamera: !noCamera))
    }
}

private struct CatalogCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "catalog", abstract: "List registered Swift assets, finishes, dimensions and example source.")
    func run() throws { try report(Catalog.describe(Catalog.builtins)) }
}

private struct Place: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Place a Swift component on a surface.")
    @OptionGroup var source: Source
    @Argument(help: "Qualified symbol, for example Furniture.Chair.") var asset: String
    @Option(help: "Root identifier. Defaults to a fresh ID.") var id: String?
    @Option(help: "Style identifier from the catalog.") var style: String?
    @Option(help: "Bottom centre of the model in metres, x,y,z.") var at = "0,0,0"
    @Option(help: "Rotation around vertical in degrees.") var yaw: Float = 0
    @Option(help: "Uniform scale.") var scale: Float = 1
    @OptionGroup var destination: Destination
    func run() throws {
        let xyz = at.split(separator: ",", omittingEmptySubsequences: false)
        guard xyz.count == 3, let x = Float(xyz[0]), let y = Float(xyz[1]), let z = Float(xyz[2])
        else { throw ValidationError("Supply --at x,y,z.") }
        var doc = try source.open()
        let node = try Catalog.place(
            Catalog.builtins.asset(asset), in: doc.scene, at: [x, y, z], id: id, style: style,
            yaw: yaw * .pi / 180, scale: scale)
        try Edit.add(parent: nil, node: node).apply(to: &doc)
        try destination.save(doc.encoded())
        try report(["output": destination.output, "path": node.id])
    }
}

private struct Restyle: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Change the default finish of a placed component.")
    @OptionGroup var source: Source
    @Option var path: String
    @Option var style: String
    @OptionGroup var destination: Destination
    func run() throws {
        var doc = try source.open()
        guard let node = doc.scene.node(at: path) else { throw SceneError.missingNode(path) }
        try Catalog.restyle(node, path: path, style: style, in: Catalog.builtins).apply(to: &doc)
        try destination.write(doc.encoded())
    }
}

private struct GameWebsite: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "game-site", abstract: "Export one Swift game and its player to a new static site directory.")
    @Argument(help: "Swift source path, or - for standard input.") var input: String
    @Option(help: "Project name for the website.") var name: String?
    @Option(help: "Trusted, staged game player directory with the bundled compiler.") var player: String
    @Option(name: .shortAndLong, help: "New site directory.") var output: String

    func run() throws {
        try GameSite.export(source: read(input), player: URL(fileURLWithPath: player),
                            name: name ?? URL(fileURLWithPath: output).lastPathComponent,
                            to: URL(fileURLWithPath: output))
        try report(["output": output])
    }
}

private struct Website: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Package a scene as a self-hosted interactive website. Does not upload anything.")
    @OptionGroup var source: Source
    @OptionGroup var destination: Destination
    @Option(help: "Trusted player.zip from Shaker's matching view/ distribution.") var player: String
    @Option(help: "Camera gate (fit, portrait, landscape).") var frame = "fit"
    @Option(help: "Tap behavior (play, focus, reset).") var tap = "play"
    @Flag(help: "Include a short synthesized click on scene taps.") var sound = false

    func run() throws {
        guard let framing = Presentation.Framing(rawValue: frame), let action = Presentation.Tap(rawValue: tap)
        else { throw ValidationError("Invalid --frame or --tap. See shaker website --help.") }
        guard player != "-" else { throw ValidationError("Supply a path to player.zip.") }
        let presentation = try Presentation(source.open(), framing: framing, tap: action, sound: sound)
        try destination.write(presentation.website(player: read(player)))
    }
}

private struct ImportModel: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import-model", abstract: "Create a project from a static GLB (metres) or STL (millimetres).")
    @Argument var input: String
    @OptionGroup var destination: Destination

    func run() throws {
        let url = URL(fileURLWithPath: input)
        let data = try read(input)
        let model: Node
        var skipped = 0
        switch url.pathExtension.lowercased() {
        case "glb": model = try ModelFile.glb(data)
        case "stl": (model, skipped) = try ModelFile.readSTL(data)
        default: throw ValidationError("Choose a .glb or .stl file.")
        }
        var scene = Scene(url.deletingPathExtension().lastPathComponent) {
            model
            Node("key", light: Light(.sun, intensity: 3)).positioned([2,4,2])
        }
        let frame = try Frame(scene)
        if let fitted = frame.focus(model.id, from: scene.camera, aspect: 1) { scene.camera = fitted }
        let dataOut = try Document(scene).encoded()
        guard dataOut.count <= 64 * 1024 * 1024 else { throw ModelReadError.budget }
        try destination.save(dataOut)
        struct Result: Encodable {
            let output: String
            let skippedTriangles: Int
        }
        try report(Result(output: destination.output, skippedTriangles: skipped))
    }
}
