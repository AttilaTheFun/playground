import Foundation

/// A Windows runtime SDK used to build Shaker does not include an on-device
/// compiler. Look only beside the editor. Never search a project or PATH.
enum WindowsToolchain {
    enum Product { case library, command, application }

    static func requiredFiles(for product: Product) -> [String] {
        var paths = [
            "shaker_toolchain/usr/bin/swift-frontend.exe",
            "shaker_toolchain/data/swift_static/wasi/libswiftCore.a",
            "shaker_toolchain/data/WASI.sdk/include/wasm32-wasip1/stdio.h",
            "shaker_sdk/manifest.json",
        ]
        if product != .library {
            paths += [
                "shaker_toolchain/usr/bin/wasm-ld.exe",
                "shaker_toolchain/data/WASI.sdk/lib/wasm32-wasip1/crt1-reactor.o",
                "shaker_toolchain/data/swift_static/wasi/wasm32/swiftrt.o",
                "shaker_toolchain/data/swift_static/clang/lib/wasip1/libclang_rt.builtins-wasm32.a",
            ]
        }
        if product == .application {
            paths += ["shaker_sdk/modules/SwiftUI.swiftmodule", "shaker_wasm_loader.exe"]
        }
        return paths
    }

    /// Each successive mode requires a superset of the preceding files.
    /// The build itself rechecks every required file before invoking a tool.
    static func capabilities(in installation: URL) -> String {
        if problem(in: installation, for: .library) != nil {
            return "The bundled compiler or SDK is incomplete. You can still edit files and open the project in SwiftPM."
        }
        if problem(in: installation, for: .command) != nil {
            return "Library builds are available. Running a product requires the complete WebAssembly linker and SDK."
        }
        if problem(in: installation, for: .application) != nil {
            return "Build libraries and run commands. SwiftUI apps require the complete SwiftUI SDK and WebAssembly loader."
        }
        return "Build libraries and run apps or commands with the bundled WebAssembly compiler."
    }

    static func problem(in installation: URL, for product: Product) -> String? {
        for path in requiredFiles(for: product) {
            let url = installation.appendingPathComponent(path)
            guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  info[.type] as? FileAttributeType == .typeRegular,
                  let bytes = info[.size] as? NSNumber, bytes.uint64Value > 0
            else {
                return "Shaker could not find a usable \(path). Keep the complete Windows app folder together, including shaker_toolchain and shaker_sdk. You can still edit this project or open it in SwiftPM."
            }
        }
        return nil
    }
}
