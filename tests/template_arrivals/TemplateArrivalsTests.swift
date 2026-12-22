import XCTest

final class TemplateArrivalsTests: XCTestCase {
    let now = ["Counter", "Living Typography", "2048", "Hacker News", "Meme Creator", "Pokédex",
               "Date Planner", "Map Explorer", "Floating Menu", "This website"]

    /// An install from before the seen list (0.57.1's templates) gains the
    /// one shipped since, and from then on has seen them all.
    func testAnInstallFromBeforeGainsTheNewTemplate() {
        let result = TemplateArrivals.arrivals(
            available: now, seen: nil, projectNames: Set(TemplateArrivals.beforeSeenList))
        XCTAssertEqual(result.add, ["Living Typography"])
        XCTAssertEqual(Set(result.seen), Set(now))
    }

    /// Deleted after it was added: seen, so not added again.
    func testADeletedTemplateStaysDeleted() {
        let result = TemplateArrivals.arrivals(available: now, seen: now, projectNames: ["Counter"])
        XCTAssertEqual(result.add, [])
        XCTAssertEqual(result.seen, now)
    }

    /// An install that deleted some of 0.57.1's templates before the list
    /// existed doesn't get those back either: only what shipped since.
    func testTemplatesDeletedBeforeTheListStayDeleted() {
        let result = TemplateArrivals.arrivals(available: now, seen: nil, projectNames: ["2048", "My app"])
        XCTAssertEqual(result.add, ["Living Typography"])
    }

    /// A project the user already made with the new template's name (New
    /// Project → Living Typography) isn't doubled.
    func testAProjectWithTheNameIsNotDoubled() {
        let result = TemplateArrivals.arrivals(
            available: now, seen: TemplateArrivals.beforeSeenList, projectNames: ["Living Typography"])
        XCTAssertEqual(result.add, [])
        XCTAssertTrue(result.seen.contains("Living Typography"))
    }

    /// A template dropped from the app stays in the seen list, so it isn't
    /// re-added if it ever ships again under the same name.
    func testARemovedTemplateStaysSeen() {
        let result = TemplateArrivals.arrivals(
            available: ["Counter"], seen: ["Counter", "Old One"], projectNames: [])
        XCTAssertEqual(result.add, [])
        XCTAssertEqual(result.seen, ["Counter", "Old One"])
    }

    /// A fresh install (no index) gets every template, all seen.
    func testAFreshInstallGetsEveryTemplate() {
        let result = TemplateArrivals.atLaunch(hasIndex: false, available: now, seen: nil, projectNames: [])
        XCTAssertEqual(result.add, now)
        XCTAssertEqual(result.seen, now)
    }

    /// Every project deleted: the index is there, empty, and stays so.
    func testDeletingTheLastProjectKeepsTheListEmpty() {
        let result = TemplateArrivals.atLaunch(hasIndex: true, available: now, seen: now, projectNames: [])
        XCTAssertEqual(result.add, [])
        XCTAssertEqual(result.seen, now)
    }

    /// Emptied before the seen list existed: only what shipped since comes.
    func testAListEmptiedBeforeTheSeenListGainsOnlyArrivals() {
        let result = TemplateArrivals.atLaunch(hasIndex: true, available: now, seen: nil, projectNames: [])
        XCTAssertEqual(result.add, ["Living Typography"])
    }

    /// Two shipped at once arrive in the app's order.
    func testSeveralArriveInTheAppsOrder() {
        let result = TemplateArrivals.arrivals(
            available: ["A", "B", "C"], seen: ["B"], projectNames: ["B"])
        XCTAssertEqual(result.add, ["A", "C"])
        XCTAssertEqual(result.seen, ["B", "A", "C"])
    }
}
