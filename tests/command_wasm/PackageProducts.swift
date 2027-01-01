// Run the editor's actual snapshot, staging, frontend, linker and WasmKit
// command paths using the app's staged toolchain and SwiftUI SDK.
// bazel run -c opt //tests/command_wasm:package_products -- /toolchain /sdk
import Foundation
import ShakerWorkspace

private enum Failure: Error { case failed(String) }

enum ToolchainCompiler {
    static func compile(files: [URL], libraries: [CompilerArguments.Library],
                        mode: CompilerArguments.Output) throws -> Data {
        let arguments = CommandLine.arguments
        let root = URL(fileURLWithPath: arguments[1])
        guard let compiler = BundledToolchain.at(root) else { throw Failure.failed("Missing toolchain") }
        let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: arguments[2]))
        let process = SceneProcess(timeout: .seconds(90))
        var invocations = 0, links = 0
        let result = try compiler.compile(files: files, libraries: libraries, sdk: sdk, mode: mode) {
            tool, args, home in
            invocations += 1
            if tool == compiler.linker { links += 1 }
            var environment = home
            #if os(Linux)
            let shared = root.deletingLastPathComponent().appendingPathComponent("lib").path
            environment["LD_LIBRARY_PATH"] = shared + ":/usr/lib/swift/linux:/usr/lib/swift/host"
            #endif
            return process.run(tool, args, environment)
        }
        guard !result.isEmpty else { throw Failure.failed("Empty product") }
        if case .library = mode {
            guard links == 0, invocations == libraries.count + 1,
                  !result.starts(with: [0, 97, 115, 109]) else { throw Failure.failed("Library was linked") }
        } else {
            guard links == 1, invocations == libraries.count + 2,
                  result.starts(with: [0, 97, 115, 109]) else { throw Failure.failed("Expected one Wasm result") }
        }
        return result
    }
}

@main private enum PackageProducts {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw Failure.failed("Pass toolchain and SDK directories") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("compile-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let kit = try ProjectTemplate.toolkit.create(at: root.appendingPathComponent("Staged Kit.shaker"))
        let folder = try open(kit)
        let library = try ProjectProgram(package: folder, building: "ProjectLibrary")
        guard case .library = try ProjectCompiler.compileProduct(library) else { throw Failure.failed("Wrong product") }
        print("PASS library compiled and emitted its module without launching")
        let cli = try ProjectProgram(package: folder, product: "MyCLI", file: nil)
        try await execute(cli, send: "Ada", expected: "Enter your name\nHello, Ada!\n")
        print("PASS CLI and private Bundle.module")
        let app = try ProjectProgram(package: folder, product: "MyApp", file: nil)
        guard case .application = try ProjectCompiler.compileProduct(app) else { throw Failure.failed("Wrong product") }
        print("PASS app linked a GUI from the same package")
        let old = kit.appendingPathComponent("Sources/MyCLI/main.swift")
        let file = kit.appendingPathComponent("Sources/MyCLI/Other Name.swift")
        try FileManager.default.moveItem(at: old, to: file)
        try Data("import ProjectLibrary\n@main enum Entry { static func main() { print(Greeting.message) } }".utf8)
            .write(to: file)
        let annotated = try ProjectProgram(package: open(kit), product: "MyCLI", file: nil)
        try await execute(annotated, send: nil, expected: "Hello\n")
        print("PASS annotated command")
        try Data("print(missingVariable)".utf8).write(to: file)
        do {
            let broken = try ProjectProgram(package: open(kit), product: "MyCLI", file: nil)
            _ = try ProjectCompiler.compileProduct(broken)
            throw Failure.failed("Accepted a broken command")
        } catch let failure as ProjectCompiler.Problem {
            guard failure.message.contains("Sources/MyCLI/Other Name.swift:1:"),
                  !failure.message.contains(root.path) else { throw failure }
        }
        print("PASS command diagnostics point to the original source")
    }

    static func open(_ url: URL) throws -> SwiftPackageFolder {
        guard let folder = try SwiftPackageFolder(opening: url, includingResources: true)
        else { throw Failure.failed("Could not open test kit") }
        return folder
    }

    static func execute(_ program: ProjectProgram, send: String?, expected: String) async throws {
        guard case let .command(wasm) = try ProjectCompiler.compileProduct(program) else {
            throw Failure.failed("Not a command")
        }
        let guest = CommandInterpreter(wasm: wasm, title: program.product, resources: program.commandResources)
        let deadline = Task {
            try await Task.sleep(for: .seconds(15))
            guest.stop()
        }
        defer { deadline.cancel(); guest.stop() }
        var output = "", input = send
        var exit: Int32?
        guest.start()
        for await event in guest.events {
            switch event {
            case .waiting:
                guard let line = input, guest.send(line) else { throw Failure.failed("Unexpected prompt") }
                input = nil
            case let .stdout(text): output += text
            case let .exited(code): exit = code
            default: throw Failure.failed(String(describing: event))
            }
        }
        guard exit == 0, output == expected, input == nil else { throw Failure.failed(output) }
    }
}
