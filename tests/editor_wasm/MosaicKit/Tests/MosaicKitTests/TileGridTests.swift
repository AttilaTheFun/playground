import MosaicKit
import Testing

private let heart = ".C.C./CGCCC/CCCCC/.CCC./..C.."

@Test func aPaintStrokeChangesOnlyOneTile() throws {
    let original = try #require(TileGrid(heart))
    let painted = original.painting(row: 0, column: 0)
    #expect(original.tiles == heart)
    #expect(painted.tiles == "CC.C./CGCCC/CCCCC/.CCC./..C..")
    #expect(painted[0, 0] == .coral)
    #expect(painted.rotated().tiles == "..CCC/.CCGC/CCCC./.CCCC/..CC.")
}

@Test func transformsAndPaletteAreReversible() throws {
    let picture = try #require(TileGrid(heart))
    #expect(picture.reflected().reflected() == picture)
    #expect(picture.rotated().rotated().rotated().rotated() == picture)
    let recolored = (0..<5).reduce(picture) { previous, _ in previous.shiftedPalette() }
    #expect(recolored == picture)
    #expect(TileGrid(Mosaic().tiles) != nil)
}

@Test func rejectIncompleteOrUnknownTiles() {
    for invalid in ["", "...../.....", "...../...../...../....../....",
                    "...../...../...../...../X....", "...../...../...../...../é..."] {
        #expect(TileGrid(invalid) == nil)
    }
}
