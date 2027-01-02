# Build and use a Swift tool

A tool transforms a value. You can call it from Swift without opening a window, put its controls in a SwiftUI view, or offer a portable build to another Shaker project. A tool returns a result. The host decides whether to preview it, update a recipe or write a file.

## Run a built-in tool

Put the [Shaker CLI](automation.md) on your PATH. For samples, create a [Creative Album](creative-projects.md#make-a-creative-album) in the browser. Open **Daybreak** and choose **Download BMP**, then open **Chime** and choose **Download WAV**. Run these commands in the folder with `Image.bmp` and `Audio.wav`.

```sh
shaker tool list
shaker tool run Shaker.LiveTrace Image.bmp --set colors=8 -o Daybreak.svg
shaker tool run Shaker.ReconstructSound Audio.wav --set level=2 -o Chime.swift
```

Use a new output filename each time. Its extension selects the format. Repeat `--set` for different fields. The input must be a regular file up to 4 MiB. The editor’s [image and audio limits](media-recipes.md#implement-a-host-resolver) apply.

| Tool | Settings | Output extensions |
| --- | --- | --- |
| [Live Trace](live-trace.md) on a BMP | `colors` from 1 (ink, default) to 16. `threshold` for ink and `smoothing` each range from 0 to 1 and default to 0.5. `minimumArea` from 0 to 65536 pixels, default 4. | `svg`, `dxf` (1 mm per pixel), `bmp`, `swift` |
| [Reconstruct Sound](media-recipes.md#turn-a-wav-into-editable-swift) on a WAV | `level` takes 0 for Compact, 1 for Balanced (Swift, CLI and MCP default) or 2 for Detailed. A fresh editor comparison starts on Compact. | `wav`, `swift` |

Both tools’ `swift` output is a self-contained `#Editor` document. Add it as a separate file to a target with `ShakerEditor` and `ShakerMedia`. To export a callable function instead, use the editor’s Swift export. The CLI reports waveform match. The editor also checks for added noise and displays the lower score as **Match**.

### Give an agent one asset

Start a stdio MCP server with `shaker mcp Image.bmp --asset`. Call `inspect` to see the applicable tools, then call `process_tool` with these arguments.

```json
{"id":"Shaker.LiveTrace","format":"svg","settings":{"colors":"8"}}
```

Decode the response’s `base64` field. While a `nextCursor` is present, pass it to `read_result` as `cursor` and append each decoded page. The server returns bytes without writing to the project. Finish reading before starting another transformation. Sound results also include `matchPercent` for the waveform and `exact` for sample equality.

### Edit a live recipe over desktop MCP

On Mac or Linux, [connect an agent to the running editor](automation.md#edit-together-in-a-desktop-window) and select **Daybreak**. Call `inspect` with `{"view":"tools"}` to get the active file's revision and enabled operations. If `live` is available, call `replace_source` with the returned revision and string values for the settings.

```json
{"revision":"<current revision>","action":"live","tool":"Shaker.LiveTrace","settings":{"colors":"8"}}
```

This appends an effect as one undoable change. To edit an existing trace, also pass its zero-based `index` as a string, such as `"0"`. If another kind of effect occupies that position, Shaker inserts the trace before it. Inspect again after an edit or file switch.

Use only the listed `actions`. For `freeze`, `unfreeze` or `flatten` of the current recipe, supply just `revision` and `action`. Referenced assets stay outside this connection’s file access. When `referencesAssets` is true, use the editor itself to freeze or flatten.

## Build your own tool

[PhotoTools](../tests/tool_wasm/PhotoTools) is a standalone Swift package. Its [Tint](../tests/tool_wasm/PhotoTools/Sources/PhotoTools/Tint.swift) tool blends an image toward grayscale. Start in a trusted Shaker checkout on macOS or Linux with Swift 6.4 and Bazel.

```sh
project="$PWD/tests/tool_wasm/PhotoTools"
swift test --package-path "$project"
```

## Call a tool in Swift

Import `ShakerEditor` and conform to `Tool`. The transformation can be asynchronous, throw errors and change the value's type. Calling `process(input:)` uses the supplied settings directly. You don't need a session, a view or a registry.

```swift
import ShakerEditor

nonisolated struct LineCount: Tool, Sendable {
    func process(input: String) async throws -> Int {
        try Task.checkCancellation()
        let count = input.split(whereSeparator: { $0.isNewline }).count
        ToolProgress.report(1)
        return count
    }
}

let count = try await LineCount().process(input: "one\ntwo")
```

Use a value type so the processing task sees a snapshot. A longer transformation should check cancellation between chunks. Report fractions from 0 to 1 with `ToolProgress.report(_:)`. For a sendable tool with sendable values, `try await tool.preview(input:progress:)` runs the snapshot away from the UI executor and forwards cancellation.

A linked Swift package can use any Swift input and output types. `ToolRegistry.register(_:tool:)` checks a provider's declared types before making it available by ID. `process(id:input:as:)` checks the actual input and result types. You can also chain calls directly. For example, pass the result of `try Tint(amount: 0.4).process(input: photo)` to Live Trace.

## Give it an interface

The default view builds controls from the tool's `@Editable` fields. A linked package can supply its own `body`, including a SwiftUI view backed by Metal. See [TintControls.swift](../tests/tool_wasm/PhotoTools/Sources/PhotoTools/TintControls.swift). In a child view, `@Environment(\.toolContext)` exposes the current input, proposed output, progress, errors, run, cancel and apply actions. Obtain the binding to the provisional settings with `context.configuration(for: Tint.self)`.

```swift
import SwiftUI
import PhotoTools
import ShakerEditor
import ShakerMedia

struct PhotoPanel: View {
    let image: RGBImage
    let revision: Int
    let use: (RGBImage) -> Void
    @State private var tint = Tint()

    var body: some View {
        ToolPanel(tool: $tint, input: image, revision: revision,
                  preview: { original, result in
            Text(result == nil ? "Processing" : "Ready")
        }, onApply: use)
    }
}
```

A panel starts a preview on appearance. Changing its settings through the context schedules a new preview. The output stays absent until the current preview succeeds. Replace the example's status label with a comparison, or pass separate `inputPreview` and `outputPreview` closures. Increment `revision` when replacing the input or settings from outside the panel. Keep the draft separate from the document until Apply.

## Offer a portable provider

A portable build runs a synchronous, throwing `PortableTool` implementation inside WebAssembly. Swift can also use this method as the asynchronous `Tool` witness. Give the provider a public default initializer. The `@Editable` type macro generates one when all its fields have defaults. The portable host draws the inspector from the declared fields. Its worker only runs the transformation. Custom SwiftUI and Metal interfaces run in apps that link the package.

Keep the value code in one or more standalone files. You can put an optional SwiftUI interface in another file or use `#if canImport(SwiftUI)` for that interface, as PhotoTools does. A full Swift package build on a SwiftUI platform checks the interface. The value compiler sees the Foundation subset of the SDK, the Shaker editor contract, `RGBImage`, `PCMBuffer` and the helpers you select.

Register the tool in the **consuming** package's [Editor.swift](../tests/tool_wasm/PhotoTools/Editor.swift).

```swift
import ShakerEditorDescription

let editors = EditorConfiguration(editors: [.source, .image], tools: [
    .tool("Fade to Gray", product: "PhotoTools", type: "Tint",
          input: "RGBImage", output: "RGBImage", symbol: "circle.lefthalf.filled"),
    .liveTrace
])
```

A registration identifies the provider as `PhotoTools.Tint`. For a portable build, use the provider's module name as `product`. The app looks for `Resources/PhotoTools/Tint.wasm` in the selected project. Include that path in the ZIP you open in the browser. The CLI and stdio MCP also accept a separate file through `--module-file`. Choose a module name that project browsers will index. Avoid `build`, `DerivedData`, `node_modules`, `Pods` and `Carthage`, which some hosts skip.

Discovery reads literal declarations and indexed paths. It never executes a package manifest or loads arbitrary code from a dependency. Omitting `tools` enables Live Trace for the Image editor and Reconstruct Sound for the Audio editor. An explicit list replaces these defaults. Use `tools: []` to disable them.

## Compile the package

The compiler and macro plugin are native executables. Use trusted tools and source. The inputs below point to the toolchain and SDK in the same checkout. The SwiftPM CLI can compile a module and run the built-in tools. It lists portable tools as unavailable. To execute them locally, use the Bazel CLI, which includes WasmKit.

On Linux, keep the installed app’s `lib/` and `shaker_toolchain/` directories together if you pass its `shaker_toolchain/usr/bin` to `--swift-bin`. The CLI uses that copy of the Swift runtime for the compiler.

For the source build below, the slim compiler looks for the Swift runtime at the standard system locations. If you installed Swift with Swiftly or in a custom directory and see a missing `libswiftCore.so`, set `--swift-bin` to the matching full toolchain’s actual `usr/bin` directory containing both `swift-frontend` and `wasm-ld`. Keep `--wasm-root` and `--shaker-sdk` as shown.

```sh
swift build --target ShakerEditor
swiftBin="$(swift build --show-bin-path)"
plugin="$swiftBin/ShakerEditorMacros"
test -x "$plugin" || plugin="$swiftBin/ShakerEditorMacros-tool"

bazel build -c opt //:shaker //tests/tool_wasm:prove \
  //shared/compiler:toolchain //apple/shaker_ios_application:shaker_sdk
out="$(bazel info -c opt bazel-bin)"
toolchain="$out/shared/compiler/toolchain/shaker_toolchain"
work="$(mktemp -d)"
"$out/shaker" build-tool \
  --package "$project" --module PhotoTools --tool Tint \
  --source Sources/PhotoTools/Tint.swift \
  --source Sources/PhotoTools/TintControls.swift \
  --shaker-path "$PWD" --macro-plugin "$plugin" \
  --swift-bin "$toolchain/usr/bin" --wasm-root "$toolchain/data" \
  --shaker-sdk "$out/apple/shaker_ios_application/shaker_sdk" \
  --output "$work/Tint.wasm"
```

The command prints the output path and its SHA-256. Use a fresh filename for each build. Repeat `--source` for each input. For helpers, repeat `--dependency Colors=Sources/Colors/Ink.swift` in dependency order. Each path is relative to the selected package and must lie under `Sources/`. The compiler stages only the selected Swift files, up to 64 files and 4 MiB in total, with at most 12 helper modules.

## Run and compare

You can exercise the complete tool without supplying a photo. The proof checks the inspector, refuses invalid settings, compares three two-pixel images and tests a 1,024 × 768 input in WasmKit. For a browser comparison, install Playwright Core, set `CHROMIUM` to a local Chrome or Chromium executable and run the second command. It replays the same schema and small images in isolated browser workers. It also checks cancellation and timeouts.

```sh
"$out/tests/tool_wasm/prove" "$work/Tint.wasm" "$project" "$work/proof.json"
node web/shaker_web_application/guest_editor_worker_test.cjs "$work/Tint.wasm" "$work/proof.json"
```

To try the CLI, create the proof's two-pixel red and blue bitmap and process it. The result contains gray values 54 and 18. `tool list` shows `available: false` for Tint while the module sits outside the package. The run command selects that external file explicitly.

```sh
cat > "$work/sample.swift" <<'SWIFT'
import Foundation
let data = Data(base64Encoded: "Qk0+AAAAAAAAADYAAAAoAAAAAgAAAAEAAAABABgAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAD//wAAAAA=")
if let data { FileHandle.standardOutput.write(data) }
SWIFT
swift "$work/sample.swift" > "$work/input.bmp"
"$out/shaker" tool list --package "$project"
"$out/shaker" tool run PhotoTools.Tint "$work/input.bmp" \
  --package "$project" --module-file "$work/Tint.wasm" \
  --set amount=1 --output "$work/output.bmp"
```

For MCP, start the stdio server with that single input and explicitly authorize the provider.

```sh
"$out/shaker" mcp "$work/input.bmp" --asset --tool-package "$project" \
  --allow-tool PhotoTools.Tint --module-file "$work/Tint.wasm"
```

Use `inspect` to list settings. Call `process_tool` with `{"id":"PhotoTools.Tint","format":"bmp","settings":{"amount":"1"}}`. The response contains Base64 data. When `nextCursor` is present, pass it to `read_result` as `cursor`. A new successful transformation retires the old result.

## Try it in the Image editor

The project using the tool can be a separate package. Its `Editor.swift` must register the tool and enable the corresponding Image or Audio editor. The following example generates a small library called Palette with one image recipe, a red-to-blue gradient with a mirror effect. It uses the same registration as PhotoTools. For a standalone SwiftPM build, place Palette beside a checkout named `shaker`. The browser can edit the recipe without resolving SwiftPM dependencies.

```sh
bazel build -c opt //tests/tool_wasm:fixture
"$out/tests/tool_wasm/fixture" "$project/Editor.swift" "$work/Palette"
mkdir -p "$work/Palette/Resources/PhotoTools"
cp "$work/Tint.wasm" "$work/Palette/Resources/PhotoTools/Tint.wasm"
"$out/shaker" tool pack PhotoTools.Tint --package "$work/Palette" \
  --module-file "$work/Tint.wasm" --output "$work/Palette.zip"
```

On desktop, open the Palette directory. Shaker looks for `Resources/PhotoTools/Tint.wasm`. You can also pack the client directly with an external module. The directory copy above demonstrates the desktop lookup.

In the browser, choose **Project Options → Open Swift ZIP…** and select `Palette.zip`. **Open…** on a folder copies only Swift files. Ordinary native source exports omit Wasm modules. If the project is already open as a folder, keep your edits and open the packed ZIP as a separate project.

1. In Palette, select **Content → Sunset**, then **Package Tools → Fade to Gray**. Discovery reads the registration without running the tool.
2. Choose **Inspect Controls** to run the isolated inspector. It gets no image. Set Amount to 1.
3. Choose **Preview** to send the image before effects and the current settings to the tool. Preview leaves the project unchanged.
4. Choose **Use Result** to replace the recipe input. The mirror effect stays and original asset files remain intact. **Undo** restores the exact Swift source.

`tool pack` runs an isolated inspection to check the approved module's ID and input type. It includes the saved project's usual source export and one reviewed module. A conflicting copy, changed registration or existing output file stops the export. The browser accepts up to 2,048 files and 16 MiB total, including the module. Review the package contents before sharing.

To replay this flow offline with Chromium and Playwright Core, run the following after packaging. It checks all 1,536 pixels, Undo, a second tab changing the registration or source, phone layout and the folder import instructions.

```sh
bazel build -c opt //web/shaker_web_application:shaker_web_application_site
node web/shaker_web_application/browser_tool_test.cjs \
  "$out/web/shaker_web_application/shaker_web_application_site" \
  "$work/Palette.zip" "$work/screens" "$work/Palette"
```

## Limits for portable providers

| Input and output | Supported values |
| --- | --- |
| `RGBImage` | Packed RGB pixels from uncompressed 24-bit BMP. At most 4,096 on either axis and 786,432 pixels total. |
| `PCMBuffer` | Mono or stereo WAV at 8–96 kHz, decoded to interleaved Int16. At most 1,200,000 samples across both channels. |
| `String` | Strict UTF-8 text. |

Each portable tool returns the same type it accepts. The host strips container metadata from audio and image grants and validates the returned value. A tool can use up to 32 named settings, with 4 KiB per text value and 16 KiB in total. The inspector supports Booleans, numbers, integers and single-line text.

The runner accepts WebAssembly 1 modules up to 32 MiB. Project import limits can be lower. A message carries a header of at most 64 KiB and a value of at most 4 MiB. Every invocation gets a fresh interpreter or worker, a 128 MiB memory ceiling and a ten-second deadline. The native interpreter also meters instructions. A timeout, trap, invalid output or stale response discards the result. A guest has no access to the project directory, network or application services.
