#if os(macOS) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace

/// Build only an explicitly chosen, self-contained SwiftUI app. No
/// SwiftPM, user tool flags, external packages, provisioning or app launch.
enum ProjectExportApple {
    static var macArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    static func build(source: String, name: String, iphone: Bool) throws -> Data {
        try build(inputs: [("App.swift", source)], name: name, iphone: iphone)
    }

    static func build(program: ProjectProgram, name: String, iphone: Bool) throws -> Data {
        try build(inputs: ProjectExportInput.appleInputs(program), name: name, iphone: iphone)
    }

    private static func compile(inputs: [(path: String, source: String)], iphone: Bool) throws -> Data {
        try ProjectExportInput.validateDirectBuild(inputs: inputs)
        let files = FileManager.default
        let stage = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        let sdkName = iphone ? "iphoneos" : "macosx"
        let sdk = try ProjectExportTool.apple.run("/usr/bin/xcrun", ["--sdk", sdkName, "--show-sdk-path"], in: stage)
        guard sdk.hasPrefix("/"), sdk.hasSuffix(".sdk"), !sdk.contains("\n") else {
            throw ProjectExportTool.Problem(message: "Install Xcode with the \(sdkName) SDK or export the sources.")
        }
        let output = stage.appendingPathComponent("ExportedApp")
        // File boundaries matter to Swift. No project path becomes an argument.
        var filesToCompile = [String]()
        var names = [String: String]()
        for (index, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let file = index == 0 ? "App.swift" : "ShakerInput\(index).swift"
            let url = stage.appendingPathComponent(file)
            try Data(input.source.utf8).write(to: url, options: .withoutOverwriting)
            filesToCompile.append(file)
            names[file] = input.path
            names["./" + file] = input.path
            names[url.path] = input.path
        }
        let target = iphone ? "arm64-apple-ios17.0" : macArchitecture + "-apple-macosx14.0"
        var args = ["--sdk", sdkName, "swiftc", "-sdk", sdk, "-target", target, "-j", "1",
                    "-parse-as-library", "-module-name", "ExportedApp", "-O", "-no-toolchain-stdlib-rpath",
                    "-module-cache-path", stage.appendingPathComponent("Modules").path,
                    "-file-prefix-map", stage.path + "=.", "-debug-prefix-map", stage.path + "=."]
        if iphone { args += ["-Xlinker", "-no_adhoc_codesign"] }
        do {
            try ProjectExportTool.apple.run("/usr/bin/xcrun", args + ["-o", output.path] + filesToCompile, in: stage)
        } catch let error as ProjectExportTool.Problem {
            throw ProjectExportTool.Problem(message: ProjectExportInput.diagnostics(error.message, paths: names))
        }
        let executable = try Data(contentsOf: output)
        guard executable.starts(with: [0xcf, 0xfa, 0xed, 0xfe]),
              executable.range(of: Data(stage.lastPathComponent.utf8)) == nil else {
            throw ProjectExportTool.Problem(message: "The compiler output cannot be shared safely. Review the sources in Xcode.")
        }
        try ProjectExport.checkForPrivateMaterial(executable, name: "ExportedApp")
        return executable
    }

    private static func title(_ name: String) -> String {
        let label = String(name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.prefix(42))
            .trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? "My App" : label
    }

    private static func build(inputs: [(path: String, source: String)], name: String, iphone: Bool) throws -> Data {
        if iphone {
            let executable = try compile(inputs: inputs, iphone: true)
            let title = title(name)
            let info = try metadata(name: title, iphone: true)
            let prefix = "Payload/" + title + ".app/"
            let path = prefix + "ExportedApp"
            return try ProjectExport.zip([prefix + "Info.plist": info, path: executable], executables: [path])
        }

        return try withMacApplication(inputs: inputs, name: name) { volume, title in
            let stage = volume.deletingLastPathComponent()
            let disk = stage.appendingPathComponent("Export.dmg")
            _ = try ProjectExportTool.apple.run("/usr/bin/hdiutil", ["create", "-fs", "HFS+", "-format", "UDZO",
                                                "-volname", title, "-srcfolder", volume.path, disk.path], in: stage)
            return try Data(contentsOf: disk)
        }
    }

    /// Assemble the complete app in its own directory. The caller can
    /// package or inspect that exact directory before it goes away.
    static func withMacApplication<Result>(inputs: [(path: String, source: String)], name: String,
                                           _ use: (URL, String) throws -> Result) throws -> Result {
        let executable = try compile(inputs: inputs, iphone: false)
        let title = title(name)
        let info = try metadata(name: title, iphone: false)
        let files = FileManager.default
        let stage = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        let volume = stage.appendingPathComponent("Volume", isDirectory: true)
        let contents = volume.appendingPathComponent(title + ".app/Contents")
        let bin = contents.appendingPathComponent("MacOS")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        let binary = bin.appendingPathComponent("ExportedApp")
        try executable.write(to: binary, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return try use(volume, title)
    }

    static func metadata(name: String, iphone: Bool) throws -> Data {
        var info: [String: Any] = [
            "CFBundleExecutable": "ExportedApp", "CFBundleName": name, "CFBundleDisplayName": name,
            "CFBundleIdentifier": "dev.shaker.exported.a" + UUID().uuidString.lowercased(),
            "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "CFBundleSupportedPlatforms": [iphone ? "iPhoneOS" : "MacOSX"],
        ]
        if iphone {
            info["MinimumOSVersion"] = "17.0"
            info["UIDeviceFamily"] = [1, 2]
            info["UILaunchScreen"] = [String: String]()
            info["LSRequiresIPhoneOS"] = true
        } else {
            info["LSMinimumSystemVersion"] = "14.0"
            info["NSHighResolutionCapable"] = true
            info["NSPrincipalClass"] = "NSApplication"
        }
        return try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    }
}
#endif
