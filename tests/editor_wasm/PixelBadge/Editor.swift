import ShakerEditorDescription

let editors = EditorConfiguration(
    editors: [
        .editor("Tile Studio", product: "MosaicKit", type: "MosaicEditor", accepts: .conforming(to: "TilePicture"),
                symbol: "square.grid.2x2"),
        .editor("Badge Caption", product: "MosaicKit", type: "CaptionEditor", accepts: .type("Badge"),
                symbol: "text.bubble"),
        .source,
    ],
    navigator: .content
)
