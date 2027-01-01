import ShakerEditor

/// Clients can expose this one field on a model of their own.
public protocol TilePicture {
    var tiles: String { get set }
}

/// Each slash begins a new row. The five symbols are the palette below.
@Editable public struct Mosaic: TilePicture {
    @Editable(value: "...../...../...../...../.....") public var tiles: String
}

/// A fixed-size bitmap with one symbol per cell. Invalid input never gets
/// silently padded or truncated into an editable picture.
public struct TileGrid: Equatable, Sendable {
    public enum Ink: Character, Sendable {
        case navy = ".", coral = "C", gold = "G", turquoise = "T", white = "W"

        public var next: Self {
            switch self {
            case .navy: .coral
            case .coral: .gold
            case .gold: .turquoise
            case .turquoise: .white
            case .white: .navy
            }
        }
    }

    public static let side = 5
    private var cells: [Ink]

    public init?(_ tiles: String) {
        guard tiles.utf8.count == 29 else { return nil }
        let rows = tiles.split(separator: "/", omittingEmptySubsequences: false)
        guard rows.count == Self.side, rows.allSatisfy({ $0.count == Self.side }) else { return nil }
        let cells = rows.flatMap { $0.compactMap(Ink.init(rawValue:)) }
        guard cells.count == Self.side * Self.side else { return nil }
        self.cells = cells
    }

    public var tiles: String {
        (0..<Self.side).map { row in
            String((0..<Self.side).map { self[row, $0].rawValue })
        }.joined(separator: "/")
    }

    public subscript(row: Int, column: Int) -> Ink {
        cells[row * Self.side + column]
    }

    public func painting(row: Int, column: Int) -> Self {
        var copy = self
        copy.cells[row * Self.side + column] = self[row, column].next
        return copy
    }

    public func rotated() -> Self {
        remap { row, column in self[Self.side - 1 - column, row] }
    }

    public func reflected() -> Self {
        remap { row, column in self[row, Self.side - 1 - column] }
    }

    public func shiftedPalette() -> Self {
        remap { row, column in self[row, column].next }
    }

    private func remap(_ color: (Int, Int) -> Ink) -> Self {
        var copy = self
        copy.cells = (0..<Self.side).flatMap { row in (0..<Self.side).map { color(row, $0) } }
        return copy
    }
}
