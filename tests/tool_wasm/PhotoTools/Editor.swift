import ShakerEditorDescription

let editors = EditorConfiguration(editors: [.source, .image], tools: [
    .tool("Fade to Gray", product: "PhotoTools", type: "Tint",
          input: "RGBImage", output: "RGBImage", symbol: "circle.lefthalf.filled"),
    .liveTrace
])
