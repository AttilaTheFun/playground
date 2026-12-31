#if os(macOS) && canImport(ShakerWorkspace)
import Foundation
import ShakerWorkspace

/// Assemble an unsigned offline WebView app. The SDK is a separate,
/// explicit selection. The project supplies data assets only. No Gradle,
/// annotation processor, user Java, project script or signing step runs.
enum ProjectExportAndroid {
    private typealias Problem = ProjectExportTool.Problem
    private static let buildTools = "build-tools/35.0.0/"

    private struct SDK {
        let aapt: String, align: String, dex: String, api: String

        init(_ selection: URL, excluding roots: [URL]) throws {
            guard let sdk = try PackageDirectory(opening: selection) else { throw missingSDK }
            let base = sdk.url.path + "/"
            for folder in roots {
                let path = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
                if base.hasPrefix(path) { throw missingSDK }
            }
            let files = FileManager.default
            guard !["Package.swift", "index.html", "build.gradle", ".git"].contains(where: {
                files.fileExists(atPath: base + $0)
            }) else { throw missingSDK }
            func path(_ name: String, tool: Bool = false) throws -> String {
                let url = sdk.url.appendingPathComponent(name)
                guard url.resolvingSymlinksInPath().path.utf8.elementsEqual(url.path.utf8),
                      let info = try? files.attributesOfItem(atPath: url.path),
                      info[.type] as? FileAttributeType == .typeRegular else { throw missingSDK }
                if tool {
                    guard files.isExecutableFile(atPath: url.path) else { throw missingSDK }
                    #if os(macOS)
                    // Refuse command wrappers, including shell scripts.
                    let reader = try FileHandle(forReadingFrom: url)
                    defer { try? reader.close() }
                    let magic = Array(try reader.read(upToCount: 4) ?? Data())
                    let binaries: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe], [0xca, 0xfe, 0xba, 0xbf]]
                    guard binaries.contains(magic) else { throw missingSDK }
                    #endif
                }
                return url.path
            }
            aapt = try path(buildTools + "aapt2", tool: true)
            align = try path(buildTools + "zipalign", tool: true)
            dex = try path(buildTools + "lib/d8.jar")
            api = try path("platforms/android-35/android.jar")
            try sdk.check()
        }
    }

    private static var missingSDK: Problem {
        Problem(message: "Select a trusted Android SDK folder outside the project with Platform 35 and Build Tools 35.0.0.")
    }

    static func build(site: [String: Data], name: String, sdk selection: URL, excluding roots: [URL]) throws -> Data {
        let scope = selection.startAccessingSecurityScopedResource()
        defer { if scope { selection.stopAccessingSecurityScopedResource() } }
        let sdk = try SDK(selection, excluding: roots)
        let project = try ProjectNative.android(site: site, name: name)
        // The project generator verifies that every asset stays below
        // assets/site with a unique filename on case-insensitive volumes.
        let main = "app/src/main/"
        guard let launcher = project[main + "java/dev/shaker/exported/MainActivity.java"],
              let strings = project[main + "res/values/strings.xml"],
              let manifest = project[main + "AndroidManifest.xml"],
              let settings = project["app/build.gradle"] else { throw ProjectExportError.empty }
        let config = String(decoding: settings, as: UTF8.self)
        guard let group = config.range(of: #"applicationId 'org\.example\.shaker\.app[a-z0-9]+'"#, options: .regularExpression),
              let identifier = config[group].split(separator: "'").last else { throw ProjectExportError.unsafePath }
        let xml = String(decoding: manifest, as: UTF8.self)
            .replacingOccurrences(of: "<manifest ", with: "<manifest package=\"\(identifier)\" ")
        let files = FileManager.default
        let stage = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        for folder in ["classes", "dex", "res/values"] {
            try files.createDirectory(at: stage.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try launcher.write(to: stage.appendingPathComponent("MainActivity.java"))
        try Data(xml.utf8).write(to: stage.appendingPathComponent("AndroidManifest.xml"))
        try strings.write(to: stage.appendingPathComponent("res/values/strings.xml"))
        for (path, data) in site {
            try Task.checkCancellation()
            try ProjectExport.checkForPrivateMaterial(data, name: path)
            let file = stage.appendingPathComponent("assets/site/" + path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .withoutOverwriting)
        }
        let tool = ProjectExportTool.android
        try tool.run(sdk.aapt, ["compile", "--dir", "res", "-o", "compiled.zip"], in: stage)
        try tool.run(sdk.aapt, ["link", "-I", sdk.api, "--manifest", "AndroidManifest.xml", "-A", "assets",
                               "--min-sdk-version", "26", "--target-sdk-version", "35", "--version-code", "1",
                               "--version-name", "1.0", "-o", "base.apk", "compiled.zip"], in: stage)

        let limits = ["-J-XX:ActiveProcessorCount=1", "-J-Xmx128m", "-J-Duser.home=" + stage.path]
        try tool.run("/usr/bin/javac", limits + ["-proc:none", "-g:none", "-source", "8", "-target", "8",
                     "-bootclasspath", sdk.api, "-classpath", "classes", "-d", "classes", "MainActivity.java"], in: stage)
        try tool.run("/usr/bin/jar", limits + ["cMf", "app.jar", "-C", "classes", "."], in: stage)
        try tool.run("/usr/bin/java", ["-Xmx192m", "-XX:ActiveProcessorCount=1", "-Duser.home=" + stage.path,
                     "-cp", sdk.dex, "com.android.tools.r8.D8", "--release", "--lib", sdk.api,
                     "--min-api", "26", "--output", "dex", "app.jar"], in: stage)
        try tool.run("/usr/bin/zip", ["-X", "-q", "-j", "base.apk", "dex/classes.dex"], in: stage)
        try tool.run(sdk.align, ["4", "base.apk", "unsigned.apk"], in: stage)
        try tool.run(sdk.align, ["-c", "4", "unsigned.apk"], in: stage)
        let report = try tool.run(sdk.aapt, ["dump", "badging", "unsigned.apk"], in: stage)
        guard report.contains("package: name='\(identifier)'"),
              report.contains("launchable-activity: name='dev.shaker.exported.MainActivity'") else {
            throw Problem(message: "The Android package failed verification. Export an Android Studio project.")
        }
        return try Data(contentsOf: stage.appendingPathComponent("unsigned.apk"))
    }
}
#endif
