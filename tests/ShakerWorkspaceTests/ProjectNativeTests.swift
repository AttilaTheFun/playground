import Foundation
import ShakerWorkspace
import Testing

private let sampleApp = """
import SwiftUI
@main struct Counter: App {
    var body: some Scene { WindowGroup { Text("Hello!") } }
}
"""

@Test(arguments: ["ios", "macos"])
func nativeProjectHasASharedRunnableTarget(_ platform: String) throws {
    let name = "Jo's Tap & Count <100%> 🚀"
    let files = try ProjectNative.apple(source: sampleApp, name: name, platform: platform)
    #expect(files["App/App.swift"] == Data(sampleApp.utf8))
    let plist = try #require(files["App.xcodeproj/project.pbxproj"])
    let root = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
    let objects = try #require(root["objects"] as? [String: [String: Any]])
    func object(_ id: Any?) throws -> [String: Any] {
        let key = try #require(id as? String)
        return try #require(objects[key])
    }
    let project = try object(root["rootObject"])
    let ids = try #require(project["targets"] as? [String])
    let id = try #require(ids.first)
    let app = try object(id)
    #expect(app["productType"] as? String == "com.apple.product-type.application")
    let product = try object(app["productReference"])
    #expect(product["path"] as? String == name + ".app")
    let phases = try #require(app["buildPhases"] as? [String])
    let sources = try #require(try phases.map { try object($0) }.first { $0["isa"] as? String == "PBXSourcesBuildPhase" })
    let file = try object((sources["files"] as? [String])?.first)
    let source = try object(file["fileRef"])
    #expect(source["path"] as? String == "App.swift")
    let configurations = try object(app["buildConfigurationList"])
    let builds = try #require(configurations["buildConfigurations"] as? [String])
    #expect(builds.count == 2)
    for build in builds {
        let configuration = try object(build)
        let settings = try #require(configuration["buildSettings"] as? [String: String])
        #expect(settings["SDKROOT"] == (platform == "ios" ? "iphoneos" : "macosx"))
        #expect(settings["GENERATE_INFOPLIST_FILE"] == "YES")
        #expect(settings["PRODUCT_NAME"] == name)
        #expect(settings["PRODUCT_BUNDLE_IDENTIFIER"] == "org.example.shaker.appjostapcount100")
        #expect(settings["DEVELOPMENT_TEAM"] == nil)
    }
    let xml = try #require(files["App.xcodeproj/xcshareddata/xcschemes/App.xcscheme"])
    let scheme = String(decoding: xml, as: UTF8.self)
    #expect(scheme.contains("BlueprintIdentifier=\"\(id)\""))
    #expect(scheme.contains("Jo's Tap &amp; Count &lt;100%&gt; 🚀.app"))
    #expect(scheme.contains("<LaunchAction"))
}

@Test func nativeAndroidProjectEmbedsTheWholeWebsite() throws {
    let site = [
        "index.html": Data("<canvas></canvas>".utf8),
        "app.wasm": Data([0, 97, 115, 109, 1, 0, 0, 0]),
        "runtime/boot.js": Data("export const ok = true".utf8),
        "assets/images/été 1.png": Data([0, 255, 0]),
        "IsomerThirdPartyNotices.txt": Data("License".utf8),
    ]
    let files = try ProjectNative.android(site: site, name: "Jo's Tap & Count")
    let root = "app/src/main/"
    for (path, bytes) in site {
        #expect(files[root + "assets/site/" + path] == bytes)
    }
    func text(_ key: String) throws -> String { String(decoding: try #require(files[key]), as: UTF8.self) }
    let manifest = try text(root + "AndroidManifest.xml")
    let activity = try text(root + "java/dev/shaker/exported/MainActivity.java")
    #expect(try text("settings.gradle").contains("include ':app'"))
    #expect(try text("app/build.gradle").contains("applicationId 'org.example.shaker.appjostapcount'"))
    #expect(try text(root + "res/values/strings.xml").contains("\"Jo's Tap &amp; Count\""))
    #expect(manifest.contains("dev.shaker.exported.MainActivity"))
    #expect(!manifest.contains("uses-permission"))
    #expect(activity.contains("appassets.androidplatform.net"))
    #expect(activity.contains("application/wasm"))
    #expect(activity.contains("text/javascript"))
    #expect(activity.contains("setAllowFileAccess(false)"))
    #expect(activity.contains("setAllowContentAccess(false)"))
    #expect(activity.contains("setBlockNetworkLoads(true)"))
    #expect(!activity.contains("addJavascriptInterface"))
    #expect(!files.keys.contains("local.properties"))
}

@Test func nativeProjectsRejectInvalidInputs() throws {
    let html = Data("<h1>Hi</h1>".utf8)
    let site = ["index.html": html]
    _ = try ProjectNative.android(site: site, name: "宇宙")
    for name in ["  ", ".hidden", "../app", "App\\Name", "A\";B", "$(SRCROOT)", "A\nB", "A\u{ffff}"] {
        #expect(throws: ProjectNative.Failure.invalidName) {
            try ProjectNative.apple(source: sampleApp, name: name, platform: "macos")
        }
        #expect(throws: ProjectNative.Failure.invalidName) { try ProjectNative.android(site: site, name: name) }
    }
    #expect(throws: ProjectNative.Failure.unsupportedPlatform) {
        try ProjectNative.apple(source: sampleApp, name: "App", platform: "tvos")
    }
    #expect(throws: ProjectNative.Failure.missingApp) {
        try ProjectNative.apple(source: "import SwiftUI", name: "App", platform: "ios")
    }
    #expect(throws: ProjectNative.Failure.missingIndex) {
        try ProjectNative.android(site: ["site/index.html": html], name: "App")
    }
    for path in ["", "/etc/a", "../x", "..\u{2f}\u{301}x", "a//b", "a/./b", "a/", "foo\\bar",
                 ".hidden", "a\u{0}b", "%2e%2e/foo", "index.html/file.js", "INDEX.html", "x?y", "a#b"] {
        var unsafe = site
        unsafe[path] = html
        #expect(throws: ProjectNative.Failure.invalidAsset) {
            try ProjectNative.android(site: unsafe, name: "App")
        }
    }
}
