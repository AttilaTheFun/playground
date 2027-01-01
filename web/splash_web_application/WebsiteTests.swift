import Foundation
@_spi(Office) import ShakerMedia
import Testing

private let site = URL(fileURLWithPath: "web/splash_web_application/splash_web_application_site", isDirectory: true)

private func page(_ path: String) throws -> String {
    try String(contentsOf: site.appendingPathComponent(path + "index.html"), encoding: .utf8)
}

@Test func homeOpensTheEditorAndShowsAnEditableExample() throws {
    let home = try page("")
    #expect(home.contains("A sketchbook in Swift"))
    for path in ["app/", "quick-start/", "documentation/downloads/", "examples/meridian/", "examples/typography/"] {
        #expect(home.contains("href=\"./" + path + "\""))
    }
    #expect(home.contains("Open Examples in Shaker"))
    #expect(home.contains("Natural"))
    #expect(home.contains(#"src="./assets/meridian.webp""#))
    for name in ["meridian", "studio", "eclipse"] {
        let file = site.appendingPathComponent("assets/" + name + ".webp")
        #expect(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 0)
    }
}

@Test func downloadsLinkToTheFullFontLicenseShownInSettings() throws {
    let path = "ShakerThirdPartyNotices.txt"
    let downloads = try page("documentation/downloads/")
    #expect(downloads.contains(#"<base href="../../">"#))
    #expect(downloads.contains("href=\"./" + path + "\""))
    let notices = try Data(contentsOf: site.appendingPathComponent(path))
    #expect(notices.range(of: Data(OfficePDFTypeface.license.utf8)) != nil)
}

@Test func exampleMenusAndArticlesFollowTheSwiftPackage() throws {
    let examples = [
        "meridian": "PocketWatch/PocketWatch.swift",
        "living-room": "LivingRoom/LivingRoom.swift",
        "countertop": "FallingVase/Countertop.swift",
        "typography": "LivingTypography/LivingTypography.swift",
        "meme-creator": "MemeCreator/MemeCreatorScreen.swift",
        "map-explorer": "MapExplorer/MapExplorerScreen.swift",
        "date-planner": "DatePlanner/PlannerStore.swift",
        "hacker-news": "HackerNews/Feed.swift",
        "pokedex": "Pokedex/Models.swift",
        "2048": "Game2048/Game2048.swift",
        "slalom": "Slalom/Course.swift",
    ]
    for path in ["examples/", "examples/browse/"] {
        let menu = try page(path)
        for id in examples.keys {
            #expect(menu.contains("href=\"./examples/" + id + "/\""))
        }
    }
    for (id, file) in examples {
        let article = try page("examples/" + id + "/")
        #expect(article.contains(#"<base href="../../">"#))
        #expect(article.contains(#"href="./app/""#))
        #expect(article.contains("/blob/main/Examples/Sources/" + file))
        #expect(article.contains(#"href="./documentation/projects/""#))
    }
}

@Test func quickStartGoesFromEditingAProductToBuildingThePackage() throws {
    let start = try page("quick-start/")
    for action in ["Choose Product", "Run Product", "Game2048.swift", "Sources/Game2048", "Swift ZIP"] {
        #expect(start.contains(action))
    }
    #expect(start.contains(#"href="./documentation/projects/""#))
    let guide = try page("documentation/projects/")
    for path in ["Package.swift", "Editor.swift"] {
        #expect(guide.contains("/blob/main/Examples/" + path))
    }
    #expect(guide.contains("swift run LivingRoom"))
    for text in ["#Preview", "Content", "Files", "Configure Editors", "Creative Album", "New Media", "Design Workshop", "STL and DXF", "Open Swift ZIP", "Download Library"] {
        #expect(guide.contains(text))
    }
}

@Test func studioEditsSwiftAndPlaybackUsesTheNativeProduct() throws {
    let studio = try page("documentation/studio/")
    for text in ["Falling Vase", "Move G", "Open With", "Show Declaration", "Show context",
                 "Download Swift ZIP", "Examples/Sources/SceneEditors/Scenes.swift"] {
        #expect(studio.contains(text))
    }
    #expect(!studio.contains("Save a version"))
    let animation = try page("documentation/animation/")
    for text in ["PocketWatch", "Package.swift", "Follow camera", "Metal"] {
        #expect(animation.contains(text))
    }
    #expect(!animation.contains("Open Watch in 3D Studio"))
    #expect(try page("examples/map-explorer/").contains("OpenStreetMap"))
}

@Test func navigationDoesNotDependOnSeparatePlayersOrOldTemplateQueries() throws {
    for path in ["", "quick-start/", "documentation/", "examples/", "examples/browse/", "examples/slalom/"] {
        let document = try page(path)
        for oldLink in ["./examples/counter/", "./examples/website/", "./play/", "./orbit/", "./examples/orbit/", "ISO_SHAKER_TEMPLATE="] {
            #expect(!document.contains(oldLink))
        }
    }
}
