// swift-tools-version: 5.9
// The SwiftPM manifest rules_swift_package_manager consumes: isomer's Swift
// (its Foundation and frameworks off Apple, SwiftUI) and AgentUI (the agent
// page), by version, and Shireworks' kit (the iPhone and
// Mac apps tell Applications the build they are, show its update sheet,
// report crashes and file bug reports), at 0.3.0; build_tools, CI's.
import PackageDescription

let package = Package(
    name: "shaker_swift_packages",
    platforms: [.macOS("15.0")],
    dependencies: [
        // Shaker command-line tool. Keep the version in sync with the root package.
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
        .package(url: "https://github.com/AttilaTheFun/isomer.git", exact: "0.87.1"),
        // The package catalog uses the same SQLite package as Isomer.
        .package(url: "https://github.com/AttilaTheFun/swift_sql.git", exact: "0.35.0"),
        // AgentUI, whose Markdown is a product of its own (MarkdownViews, since
        // 0.39), shared with the other apps that render Markdown. 0.57.2 for
        // isomer 0.72: its Quick Look preview is Apple's alone, as the files
        // it opens are (canImport(QuickLook) is true on Android and the web
        // from 0.72).
        .package(url: "https://github.com/AttilaTheFun/agent_ui.git", exact: "0.57.2"),
        // ShireworksKit: the build it is for Shireworks' Applications, its
        // update sheet, crash reports, and shake to report for someone signed
        // in to the shared GitHub sign-in, where the build carries its keys
        // (CI's, //tools/signing). It replaced UpdateKit and ShakeKit.
        .package(url: "https://github.com/AttilaTheFun/shireworks_kit.git", exact: "0.3.0"),
        // build_tools: CI's shared tools, built here and run by the release
        // jobs: `sign` (an APK, a Mac app, an iPhone app, with the release
        // environment's keys), `icons` (the Apple apps' icon as Xcode draws it), `release` (a draft's files attached) and
        // `proof-diff`. CI's alone: no app depends on it.
        .package(url: "https://github.com/AttilaTheFun/build_tools.git", exact: "0.17.0"),
    ]
)
