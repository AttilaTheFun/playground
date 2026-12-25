import Foundation
import XCTest

/// `WebRunPath` decides which file a request to the in-app web-run server maps
/// to: the bundled page's own files or the current build, each run reached at
/// its own address. These check that a request resolves to a file in the
/// page's folder or the build, and to nothing otherwise.
final class WebRunPathTests: XCTestCase {
    var site = URL(fileURLWithPath: "/")       // the bundled page's folder
    var sibling = URL(fileURLWithPath: "/")    // a neighbouring folder

    override func setUpWithError() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("web-run-\(UUID().uuidString)")
        // The page's folder, and a neighbour whose name begins the same way.
        site = base.appendingPathComponent("site")
        sibling = base.appendingPathComponent("site2")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try "<html>".write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "other".write(to: sibling.appendingPathComponent("other.txt"), atomically: true, encoding: .utf8)
        self.base = base
    }
    var base = URL(fileURLWithPath: "/")
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: base) }

    func read(_ route: WebRunPath.Route) -> String? {
        guard case .file(let url) = route, let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: within — a file in the folder resolves, anything elsewhere is nil.

    func testServesAFileInThePageFolder() throws {
        let url = try XCTUnwrap(WebRunPath.within(site, "index.html"))
        XCTAssertEqual(String(decoding: try Data(contentsOf: url), as: UTF8.self), "<html>")
    }

    func testTheFolderRootResolves() {
        XCTAssertNotNil(WebRunPath.within(site, ""))
    }

    func testAPathAboveTheFolderResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "../site2/other.txt"))
    }

    func testAPercentEncodedPathAboveTheFolderResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "%2e%2e%2fsite2%2fother.txt"))
    }

    func testAMixedCasePercentEncodedPathResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "%2E%2E%2Fsite2%2Fother.txt"))
    }

    func testAPartlyEncodedPathAboveTheFolderResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "%2e%2e/site2/other.txt"))
    }

    func testADoublyEncodedPathResolvesToNothing() {
        // Decodes once to "%2e%2e/…", which still holds an encoded byte.
        XCTAssertNil(WebRunPath.within(site, "%252e%252e%252fsite2%252fother.txt"))
    }

    func testANeighbourWithTheSameNamePrefixResolvesToNothing() {
        // site2 begins with site as text but is a different folder.
        XCTAssertNil(WebRunPath.within(site, "../site2/other.txt"))
    }

    func testAPathWithANulByteResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "index.html%00.png"))
    }

    func testAPathWithABackslashResolvesToNothing() {
        XCTAssertNil(WebRunPath.within(site, "..\\site2\\other.txt"))
    }

    func testASymbolicLinkLeavingTheFolderResolvesToNothing() throws {
        let link = site.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: sibling.appendingPathComponent("other.txt"))
        XCTAssertNil(WebRunPath.within(site, "link"))
    }

    // MARK: route — the run's own address, and the page under it.

    func testServesOnlyAtTheRunsAddress() {
        // With the run's address, the page is served.
        XCTAssertEqual(read(WebRunPath.route(target: "/run-7f3a/index.html", secret: "run-7f3a", site: site)), "<html>")
        // Without it, or with the wrong one, nothing is.
        XCTAssertEqual(WebRunPath.route(target: "/index.html", secret: "run-7f3a", site: site), .notFound)
        XCTAssertEqual(WebRunPath.route(target: "/other/index.html", secret: "run-7f3a", site: site), .notFound)
        // An address that merely begins the same is not the run's.
        XCTAssertEqual(WebRunPath.route(target: "/run-7f3aX/index.html", secret: "run-7f3a", site: site), .notFound)
    }

    func testTheRunsAddressRootServesTheIndex() {
        XCTAssertEqual(read(WebRunPath.route(target: "/run-7f3a/", secret: "run-7f3a", site: site)), "<html>")
    }

    func testServesNothingWithoutAnAddress() {
        XCTAssertEqual(WebRunPath.route(target: "/index.html", secret: "", site: site), .notFound)
    }

    func testServesNothingOutsideThePageFolder() {
        XCTAssertEqual(
            WebRunPath.route(target: "/run-7f3a/%2e%2e%2fsite2%2fother.txt", secret: "run-7f3a", site: site),
            .notFound)
    }

    func testServesTheBuildAtTheRunsAddress() {
        XCTAssertEqual(WebRunPath.route(target: "/run-7f3a/app.wasm", secret: "run-7f3a", site: site), .build)
    }
}
