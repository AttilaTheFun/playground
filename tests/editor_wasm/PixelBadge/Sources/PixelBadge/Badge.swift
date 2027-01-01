import MosaicKit
import ShakerEditor

@Editable public struct Badge: TilePicture {
    @Editable(value: "...../...../...../...../.....") public var tiles: String
    @Editable(value: "My badge") public var caption: String
    @Editable(value: true) public var showsCaption: Bool

    public var picture: TileGrid? { TileGrid(tiles) }
}

#if canImport(SwiftUI)
import SwiftUI

public struct BadgeView: View {
    let badge: Badge

    public init(_ badge: Badge) { self.badge = badge }

    public var body: some View {
        VStack {
            if let picture = badge.picture { MosaicView(picture) }
            if badge.showsCaption { Text(badge.caption) }
        }
    }
}
#endif
