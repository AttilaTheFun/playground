import ShakerEditor

public struct MosaicEditor: Editor {
    @Editing var mosaic: Mosaic
}

#if canImport(SwiftUI)
import SwiftUI

extension TileGrid.Ink {
    public var color: Color {
        switch self {
        case .navy: Color(red: 0.08, green: 0.11, blue: 0.23)
        case .coral: Color(red: 1, green: 0.30, blue: 0.39)
        case .gold: Color(red: 1, green: 0.77, blue: 0.25)
        case .turquoise: Color(red: 0.14, green: 0.84, blue: 0.75)
        case .white: Color(red: 1, green: 1, blue: 1)
        }
    }
}

/// A reusable SwiftUI rendering of the same grid the editor paints.
public struct MosaicView: View {
    let grid: TileGrid

    public init(_ grid: TileGrid) { self.grid = grid }

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<TileGrid.side, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<TileGrid.side, id: \.self) { column in
                        Rectangle().fill(grid[row, column].color)
                    }
                }
            }
        }.aspectRatio(1, contentMode: .fit)
    }
}

extension MosaicEditor {
    public var body: some View {
        VStack(spacing: 8) {
            if let grid = TileGrid(mosaic.tiles) {
                Text("Tap a tile to change its color.")
                Text("Navy → Coral → Gold → Turquoise → White")
                VStack(spacing: 2) {
                    ForEach(0..<TileGrid.side, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(0..<TileGrid.side, id: \.self) { column in
                                let ink = grid[row, column]
                                Button {
                                    mosaic.tiles = grid.painting(row: row, column: column).tiles
                                } label: {
                                    Rectangle().fill(ink.color).frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Row \(row + 1), column \(column + 1), \(String(describing: ink))")
                            }
                        }
                    }
                }
                if grid.rotated() != grid {
                    Button("Rotate clockwise") { mosaic.tiles = grid.rotated().tiles }
                }
                if grid.reflected() != grid {
                    Button("Flip horizontally") { mosaic.tiles = grid.reflected().tiles }
                }
                Button("Cycle palette") { mosaic.tiles = grid.shiftedPalette().tiles }
            } else {
                Text("Use five rows of five dots or C, G, T, W. Separate rows with a slash.")
            }
            if mosaic.tiles != "..G../.GGG./GGTGG/.GGG./..G.." {
                Button("Use diamond") { mosaic.tiles = "..G../.GGG./GGTGG/.GGG./..G.." }
            }
            if mosaic.tiles != Mosaic().tiles {
                Button("Clear all tiles") { mosaic.tiles = Mosaic().tiles }
            }
        }.padding()
    }
}
#endif
