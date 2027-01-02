# Live Trace

Live Trace turns an RGB image into closed, colored paths. Open **Daybreak** in a new **Creative Album**, choose **Live Trace…**, then switch from **Ink** to **Color**. Compare the original with the trace or inspect **Outlines**. Adjusting a setting previews a new drawing. **Cancel** leaves the source alone.

- **Ink** turns pixels darker than the threshold into black shapes. Lighter pixels become transparent.
- **Color** fits 2–16 colors, including the background. Try eight to keep the sun and the mountain ranges in Daybreak.
- **Smoothing** at zero follows pixel edges. Increase it to simplify stepped edges into lines and quadratic curves.
- **Minimum area** merges small regions with their neighbors. Choose **Keep every pixel** for fine details.

## Keep a recipe or edit a drawing

**Apply** stores one `.trace(TraceSettings(...))` in the image recipe. **Edit Live Trace…** reopens the tool with the image as it looked at that step. Later effects stay in order.

**Freeze** caches the result and keeps the recipe. **Unfreeze** resumes editing. **Flatten…** with Live Trace as the last effect replaces the recipe with the editable paths. The original resource file stays in the project unless you [move your import to Recovery](media-recipes.md#keep-or-discard-an-original). Put pixel effects such as **Invert** before Live Trace if you want to keep a vector result when flattening.

After flattening, open **Edit Paths…**. Select an anchor or a curve control by tapping near it, then drag it or use the coordinate sliders. Pick a swatch or enter six hexadecimal digits and choose **Set Fill**. Each completed drag makes one source edit that you can undo.

**Export paths** appears when the result is a vector drawing. You can export before flattening. Choose **SVG** for scaled artwork with transparent holes. Choose **Swift…**, enter a name and use **Save Swift** for a standalone function that returns the drawing. For **DXF…**, set the millimeters per pixel and choose **Save DXF**. Each contour becomes a closed polyline with straight segments approximating curves. Color regions can share edges. Use Ink for a single silhouette.

To trace a bitmap without the editor, [run Live Trace from the CLI or MCP](wasm-tool.md#run-a-built-in-tool).

## Use the same tool from Swift

The public tool takes an `RGBImage` and returns a `VectorImage`. It needs no window. Here a four-point star becomes an editable Swift drawing, a 2 mm thick [mesh](geometry.md) and a slide. Add the four imported library products to a package executable.

```swift
import ShakerGeometry
import ShakerMedia
import ShakerOffline
import ShakerTools

let side = 136
var pixels = [UInt8]()
for y in 0..<side {
    for x in 0..<side {
        let ink = (abs(x - 68) + 4) * (abs(y - 68) + 4) < 256
        let value: UInt8 = ink ? 0 : 255
        pixels += [value, value, value]
    }
}
let scan = try RGBImage(width: side, height: side, pixels: pixels)
var badge = try await LiveTrace().process(input: scan)
guard badge.paths.count == 1 else { throw TraceFailure.vector }
badge.paths[0].fill = 0x125E62

let source = try badge.swiftFactory(named: "Spark")
let editable = try MediaDocument.image(ImageRecipe(source: .vector(badge))).swiftSource()

let loops = try badge.contours(millimetersPerPixel: 0.25)
guard loops.count == 1 else { throw TraceFailure.vector }
let meters = loops[0].map { $0 / 1_000 }
let solid = try Mesh.extrude(meters, depth: 0.002)
print(solid.inspect().closedAndOriented)

let bitmap = try badge.render(background: 0xF6EAD8)
let png = Image(width: bitmap.width, height: bitmap.height, rgb: bitmap.pixels).png()
let blank = Deck()
let picture = try blank.picture(png)
let deck = try blank.applying(.insert(picture), at: .init()).deck
let slides = try deck.pptx()
```

Save `source` in a target with `ShakerMedia` to call `makeSpark()`. For a visual editor document, save `editable` as its own Swift file in a target with `ShakerEditor` and `ShakerMedia`, such as [Creative Album](creative-projects.md#make-a-creative-album). Open it in the Image Editor and choose **Edit Paths…**. Write the `slides` data to `Spark.pptx` to share the presentation. The slide contains a raster copy, so regenerate it after changing the paths.

The XY contours use a lower-left origin. Extrusion accepts one simple loop with 3–2,048 points. For multiple islands or holes, keep the paths as SVG or DXF.

## Limits

Trace uses the Image Editor's RGB bounds of 4,096 pixels per side and 786,432 pixels total. **Import Image…** keeps supported 24-bit BMPs intact. On Apple platforms, Linux and the web, PNG and JPEG imports become RGB images on white with a long edge of at most 864 pixels. The browser and Linux accept files up to 4 MiB and check the original dimensions before decoding. PNG and JPEG dimensions must fit within 16,384 pixels per side and 16,777,216 pixels total on those hosts. Linux uses GdkPixbuf for those formats.

To provide a separate transparency mask in Swift, call `TraceSettings().trace(scan, alpha: mask)` with one byte per pixel. Values below 128 mark cutouts.

A drawing can have up to 2,048 paths and 16,384 commands. Highly textured inputs may exhaust the tracing or rendering budget earlier. Try fewer colors, raise the minimum area or crop the original.
