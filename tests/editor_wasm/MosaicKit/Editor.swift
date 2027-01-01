import ShakerEditorDescription

let editors = EditorConfiguration(
    editors: [
        .editor("Tile Studio", product: "MosaicKit", type: "MosaicEditor", accepts: .type("Mosaic")),
        .source,
    ],
    navigator: .content
)
