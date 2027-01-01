import Foundation
import ShakerEditorBuilder

/// Preserve the original proof invocation. Developers use shaker build-editor.
@main struct BuildEditorProof {
    private static let usage = """
    Usage: build_guest CHECKOUT SWIFT_BIN WASM_ROOT SHAKER_SDK MACRO_PLUGIN OUTPUT.wasm
           [--package FOLDER --module NAME --editor TYPE --source FILE [--source FILE ...]]

    Source names are relative to Sources/NAME. With no flags this builds GravityKit.
    Only use trusted source and tools.
    """

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(usage); return }
        guard args.count >= 6, args.count.isMultiple(of: 2) else { invalid() }
        let paths = args.prefix(6).map { URL(fileURLWithPath: $0).standardizedFileURL }
        var options = [String: String]()
        var sources = [String]()
        if args.count == 6 {
            options = ["--package": paths[0].appendingPathComponent("tests/editor_wasm/GravityKit").path,
                       "--module": "GravityKit", "--editor": "GravityEditor"]
            sources = ["Planet.swift", "GravityEditor.swift", "Site.swift"]
        }
        for index in stride(from: 6, to: args.count, by: 2) {
            let flag = args[index], value = args[index + 1]
            if flag == "--source" { sources.append(value) }
            else if ["--package", "--module", "--editor"].contains(flag), options[flag] == nil {
                options[flag] = value
            } else { invalid() }
        }
        guard let package = options["--package"], !package.isEmpty, let module = options["--module"],
              let editor = options["--editor"], !sources.isEmpty else { invalid() }
        do {
            let plan = try EditorBuild(package: URL(fileURLWithPath: package), module: module, editor: editor,
                                       sources: sources.map { "Sources/\(module)/" + $0 })
            _ = try plan.build(shaker: paths[0], swiftBin: paths[1], wasmRoot: paths[2], sdkRoot: paths[3],
                               macroPlugin: paths[4], output: paths[5])
            print(paths[5].path)
        } catch {
            FileHandle.standardError.write(Data("Editor build failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func invalid() -> Never {
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(1)
    }
}
