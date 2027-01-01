import PixelBadge
import Testing

@Test func theBadgeKeepsItsOwnCaption() throws {
    var badge = Badge(caption: "Hello")
    let picture = try #require(badge.picture)
    badge.tiles = picture.painting(row: 0, column: 0).tiles
    #expect(badge.tiles == "C..../...../...../...../.....")
    #expect(badge.caption == "Hello")
    #expect(badge.showsCaption)
    badge.showsCaption = false
    #expect(badge.caption == "Hello")
}
