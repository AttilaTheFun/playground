import Foundation

// Compile the fixed fixture using the same desktop reactor driver as Shaker.
// Bazel is needed only to prepare the SDK, bindings and toolchain once.
let arguments = CommandLine.arguments
guard arguments.count == 5 else {
    print("Expected the bundled toolchain, DOM SDK, Fixture.swift and output Wasm file.")
    exit(2)
}
let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
guard let compiler = BundledToolchain.at(root) else { fatalError("Missing bundled toolchain") }
let sdk = try CompilerSDK.load(root: URL(fileURLWithPath: arguments[2], isDirectory: true))
guard sdk.exports?.contains(where: { $0.hasPrefix("swift_ffi_") }) == true,
      FileManager.default.fileExists(atPath: sdk.moduleDirectory.appendingPathComponent("IsomerWebHost.swiftmodule").path)
else { fatalError("Expected the full SwiftUI web SDK") }
let source = URL(fileURLWithPath: arguments[3])
let output = URL(fileURLWithPath: arguments[4])
let driver = SceneProcess()
do {
    let bytes = try compiler.compile(files: [source], sdk: sdk) { tool, args, env in
        var environment = env
        #if os(Linux)
        let library = root.deletingLastPathComponent().appendingPathComponent("lib").path
        environment["LD_LIBRARY_PATH"] = library + ":/usr/lib/swift/linux:/usr/lib/swift/host"
        #endif
        return driver.run(tool, args, environment)
    }
    try bytes.write(to: output, options: .withoutOverwriting)
    print("Linked \(bytes.count) bytes with \(sdk.archives.count) archives")
} catch let error as CompileError {
    print(error.diagnostics)
    exit(1)
}
