import Foundation
import ShakerWorkspace
import Testing

@Test func navigationTraversesClosedAndOpenProjectsAndDependencies() throws {
    typealias ID = ProjectNavigator.ID
    var state = ProjectNavigator()
    let package = try #require(PackageSummary(source: Data("""
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(name: "Synth", dependencies: [
        .package(url: "https://github.com/AttilaTheFun/shaker.git", exact: "0.74.1")
    ], targets: [.target(name: "Music", dependencies: [.product(name: "Physics", package: "shaker")])])
    """.utf8)))
    let items = ProjectTreeItem.tree(paths: ["Sources/Music/Z.swift", "Package.swift", "Editor.swift",
                                            "Sources/Music/a.swift", "Tests/Tools.swift"], summary: package)
    func rows() -> [ProjectNavigator.Row] {
        state.rows(project: "s", title: "Synth", tree: items) +
            state.rows(project: "p", title: "Piano", tree: items)
    }
    @discardableResult func press(_ key: ProjectNavigator.Arrow) -> ID? {
        let visible = rows()
        return state.move(key, in: visible)
    }
    #expect(press(.down) == ID("s"))
    #expect(press(.right) == ID("s"))
    #expect(rows().map(\.title) == ["Synth", "Package.swift", "Sources", "Tests", "Editor.swift", "Piano"])
    #expect(press(.down) == ID("s", "Package.swift"))
    press(.right)
    #expect(press(.down) == ID("s", "/Package.swift/shaker"))
    press(.right)
    #expect(press(.right) == ID("s", "/Package.swift/shaker/Physics"))
    #expect(press(.left) == ID("s", "/Package.swift/shaker"))
    #expect(press(.left) == ID("s", "/Package.swift/shaker"))
    #expect(press(.down) == ID("s", "Sources"))
    press(.right)
    press(.right)
    press(.right)
    #expect(press(.down) == ID("s", "Sources/Music/a.swift"))
    #expect(press(.down) == ID("s", "Sources/Music/Z.swift"))
    #expect(press(.down) == ID("s", "Tests"))
    #expect(press(.down) == ID("s", "Editor.swift"))
    #expect(press(.down) == ID("p"))
    #expect(press(.up) == ID("s", "Editor.swift"))
    state.reveal(ID("p", "Sources/Music/Z.swift"))
    #expect(press(.up) == ID("p", "Sources/Music/a.swift"))
    state.setExpanded(false, ID("p"))
    #expect(state.focus == ID("p"))
    #expect(press(.down) == ID("p"))
}

@Test func rightArrowWaitsForALazyFolderWithoutJumpingAcrossProjects() {
    var state = ProjectNavigator()
    state.select(.init("one"))
    let waiting = state.rows(project: "one", title: "One", tree: []) + state.rows(project: "two", title: "Two", tree: [])
    state.move(.right, in: waiting)
    let open = state.rows(project: "one", title: "One", tree: []) + state.rows(project: "two", title: "Two", tree: [])
    #expect(state.move(.right, in: open) == .init("one"))
    let loaded = state.rows(project: "one", title: "One", tree: .init(ProjectTreeItem.tree(paths: ["Package.swift"])))
    #expect(state.move(.right, in: loaded) == .init("one", "Package.swift"))
}

@Test func filteredAncestorsCanCollapseAndKeepTheOrdinarySelectionTreeIntact() throws {
    typealias ID = ProjectNavigator.ID
    var state = ProjectNavigator()
    let tree = ProjectTreeItem.tree(paths: ["Sources/Shared/Scale.swift", "Tests/Other.swift"])
    func rows(_ query: String) -> [ProjectNavigator.Row] {
        state.rows(project: "one", title: "Music", tree: tree, query: query)
    }
    let file = ID("one", "Sources/Shared/Scale.swift")
    let folder = ID("one", "Sources/Shared")
    state.reveal(file)
    let initial = rows("").map(\.id)
    let visible = rows("scale")
    #expect(visible.map(\.title) == ["Music", "Sources", "Shared", "Scale.swift"])
    #expect(state.move(.left, in: visible) == folder)
    #expect(state.move(.left, in: visible) == folder)
    #expect(!state.isExpanded(visible[2]))
    #expect(rows("scale").map(\.title) == ["Music", "Sources", "Shared"])
    let collapsed = rows("scale")
    #expect(state.move(.left, in: collapsed) == ID("one", "Sources"))
    #expect(state.move(.right, in: collapsed) == folder)
    #expect(state.move(.right, in: collapsed) == folder)
    let reopened = rows("scale")
    #expect(state.move(.right, in: reopened) == file)
    state.setExpanded(false, row: try #require(reopened.first))
    #expect(state.focus == ID("one"))
    #expect(rows("scale").count == 1)
    #expect(rows("").map(\.id) == initial)
    state.clearSearchDisclosure()
    #expect(rows("scale").map(\.id) == visible.map(\.id))
}

@Test func filteredClosedProjectCanRequestItsFirstScanWithoutExpandingTheUnfilteredList() throws {
    var state = ProjectNavigator()
    let rows = state.rows(project: "p", title: "Piano", tree: [], query: "Piano")
    let root = try #require(rows.first)
    #expect(!root.expanded)
    state.select(root.id)
    #expect(state.move(.right, in: rows) == root.id)
    #expect(state.isExpanded(root))
    let tree = ProjectTreeItem.tree(paths: ["Package.swift"])
    let scanned = state.rows(project: "p", title: "Piano", tree: tree, query: "Piano")
    #expect(state.move(.right, in: scanned) == .init("p", "Package.swift"))
    #expect(state.rows(project: "p", title: "Piano", tree: tree).count == 1)
}
