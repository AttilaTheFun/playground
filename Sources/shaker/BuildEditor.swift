import ArgumentParser
import Foundation
import ShakerEditorBuilder

struct BuildEditor: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build-editor",
        abstract: "Compile an editor with --module, --editor, --source, --shaker-path, --macro-plugin and --output.",
        discussion: """
        For trusted code on macOS and Linux. The compiler and macro plugin run on your computer.
        No package manifest runs. Only the explicitly named Swift files are compiled with the
        Shaker runtime. Shaker still asks for permission before a guest can edit a field.

        Build //shared/compiler:toolchain and //apple/shaker_ios_application:shaker_sdk
        with Bazel in the trusted Shaker checkout to use the default tools and SDK.
        For a standalone Swift installation, supply --swift-bin, --wasm-root and --shaker-sdk.
        See docs/wasm-editor.md for the full setup.
        """)

    @Option(help: "Public editor type in that module.") var editor: String
    @OptionGroup private var options: ProviderBuildOptions

    func run() throws {
        try options.build(EditorBuild(package: options.root, module: options.module, editor: editor,
                                      sources: options.source, dependencies: options.dependency))
    }
}

struct BuildTool: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build-tool",
        abstract: "Compile a PortableTool in an explicitly selected Swift module to WebAssembly.",
        discussion: """
        Use trusted sources, compiler and macro plugin on macOS or Linux.
        The tool needs a public default initializer and transforms RGBImage,
        PCMBuffer or String into the same type. Only the selected source files
        are compiled. No package manifest runs.

        Build //shared/compiler:toolchain and //apple/shaker_ios_application:shaker_sdk
        in the trusted checkout or supply --swift-bin, --wasm-root and --shaker-sdk.
        See docs/wasm-tool.md for a working package and instructions.
        """)

    @Option(help: "Public PortableTool type in that module.") var tool: String
    @OptionGroup private var options: ProviderBuildOptions

    func run() throws {
        try options.build(EditorBuild(package: options.root, module: options.module, tool: tool,
                                      sources: options.source, dependencies: options.dependency))
    }
}

private struct ProviderBuildOptions: ParsableArguments {
    @Option(help: "Package directory containing the selected sources.") var package: String = "."
    @Option(help: "Name of the provider's Swift module.") var module: String
    @Option(help: "Swift file relative to the package, such as Sources/Paint/Color.swift. Repeat for each file.")
    var source: [String]
    @Option(help: "Helper module source, e.g. Colors=Sources/Colors/Ink.swift. Repeat in dependency order.")
    var dependency: [String] = []
    @Option(help: "Trusted Shaker checkout containing the provider runtime.") var shakerPath: String
    @Option(help: "Trusted ShakerEditorMacros host executable.") var macroPlugin: String
    @Option(help: "Directory with swift-frontend and wasm-ld.") var swiftBin: String?
    @Option(help: "Directory containing WASI.sdk and swift.xctoolchain or swift_static.") var wasmRoot: String?
    @Option(help: "Shaker SwiftUI SDK directory containing manifest.json.") var shakerSdk: String?
    @Option(name: .shortAndLong, help: "New .wasm file to create. Existing files are never replaced.")
    var output: String

    var root: URL { URL(fileURLWithPath: package).standardizedFileURL }

    func build(_ plan: EditorBuild) throws {
        func url(_ path: String) -> URL { URL(fileURLWithPath: path).standardizedFileURL }
        let checkout = url(shakerPath)
        let built = checkout.appendingPathComponent("bazel-bin")
        let tools = built.appendingPathComponent("shared/compiler/toolchain/shaker_toolchain")
        let destination = url(output)
        let digest = try plan.build(
            shaker: checkout, swiftBin: swiftBin.map(url) ?? tools.appendingPathComponent("usr/bin"),
            wasmRoot: wasmRoot.map(url) ?? tools.appendingPathComponent("data"),
            sdkRoot: shakerSdk.map(url) ?? built.appendingPathComponent("apple/shaker_ios_application/shaker_sdk"),
            macroPlugin: url(macroPlugin), output: destination)
        print(destination.path)
        print("SHA-256 \(digest)")
    }
}
