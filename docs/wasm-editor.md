# SwiftPM editors running in WebAssembly

## Paint a badge with a separate editor package

[MosaicKit](../tests/editor_wasm/MosaicKit) exports a SwiftUI view, a
`TilePicture` protocol, `MosaicEditor` and `CaptionEditor`.
[PixelBadge](../tests/editor_wasm/PixelBadge)
is a different Swift package. Its `Badge` model conforms to `TilePicture`
and adds a caption. The app associates the declaration with the guest using
the client's [Editor.swift](../tests/editor_wasm/PixelBadge/Editor.swift).

```swift
import ShakerEditorDescription

let editors = EditorConfiguration(
    editors: [
        .editor("Tile Studio", product: "MosaicKit", type: "MosaicEditor",
                accepts: .conforming(to: "TilePicture"), symbol: "square.grid.2x2"),
        .editor("Badge Caption", product: "MosaicKit", type: "CaptionEditor",
                accepts: .type("Badge"), symbol: "text.bubble"),
        .source,
    ],
    navigator: .content
)
```

Open **Heartbeat** with **Tile Studio**. Choose **Load from Package** if
the client includes `Resources/MosaicKit/MosaicEditor.wasm`. Otherwise,
use **Choose Wasm File…** to pick the built artifact. Verify the digest
and check **tiles** alone. The caption remains in the client.

1. Choose **Start Preview**. Select the top-left navy square and see it
   turn coral (`C`). Choose **Rotate clockwise**. The preview updates
   with the rotated pattern while the Swift draft stays unchanged.
2. Choose **Review Changes** to compare the original and final rows.
   **Apply to Swift** saves both actions as one edit. One Undo restores
   the original badge. **Cancel Session** discards the whole preview.
3. For a single action use **Run Once**. The host opens review immediately
   after the first tap.

Preview lets the editor see one selected value and its successive changes
for up to 32 actions. The last action opens review automatically. The
two-minute limit includes review. Leaving the editor, switching projects,
editing the source or using Undo ends the session. An unchanged value
needs no review or source edit.

The five slash-separated rows in
[Site.swift](../tests/editor_wasm/PixelBadge/Sources/PixelBadge/Site.swift)
use `.` for navy, `C` for coral, `G` for gold, `T` for turquoise and `W` for
white. The client can display a badge with `BadgeView(badge)`. The
editor operates on its own `Mosaic` with a matching `tiles: String`.
Registering a protocol routes the editor. It grants no access to a
specific field. Selecting additional fields that the guest model cannot
decode will cause it to reject the session.

The client and editor can share a local checkout of Shaker.
Keep `PixelBadge.shaker`, `MosaicKit` and `Shaker` side by side.
Use `.package(path: "../Shaker")` in each manifest in place of the
repository-relative Shaker declaration. The client also declares
`.package(path: "../MosaicKit")`. Approvals for a local Swift build are
separate from Wasm review. A source-only export leaves the compiled Wasm
out. Distribute the reviewed artifact separately or rebuild it.

## Use the editors in the browser

1. Open the source-only PixelBadge folder or its **Download Swift ZIP**
   export. Keep both compiled editors outside that ZIP. The browser finds
   the registrations in `Editor.swift` and indexes the local Swift model
   and declaration. You can edit the badge without having MosaicKit, Shaker
   or a compiler installed. Building the package still requires its dependencies.
2. Select **Heartbeat**, then **Open With** → **Tile Studio · Heartbeat**.
   Choose **Choose Wasm File…**, select `MosaicEditor.wasm` and compare its
   SHA-256 digest with the developer’s copy. Pick **tiles** and follow the
   preview steps above. The browser keeps the reviewed bytes in memory only.
3. **Apply to Swift** writes one change to the browser’s project copy.
   Undo restores the old source. Download a new Swift ZIP for a local copy.
   If another tab changed the Swift inputs, reopen the project before retrying.
4. Switch to **Badge Caption · Heartbeat**. Choose `CaptionEditor.wasm`
   and verify that editor separately. Choose only the field you want to edit.

The browser uses a dedicated Web Worker for each action. The guest receives
only the approved values and a fresh generation identifier. It has no
imports for the page’s files, project storage, network, clipboard or UI.
The shared Swift controls and review screen validate the worker’s replies.
The page ends each execution after ten seconds or when the session expires,
whichever comes first. The browser uses elapsed time instead of native fuel
metering. It requires an explicit maximum of 128 MiB or less on one
unshared 32-bit memory, and at most one funcref table capped at 200,000
entries. These limits apply to the guest’s linear memory and table.
Browser compilation and worker overhead use additional memory.

## Edit the caption on the same badge

Choose **Open With** → **Badge Caption**. This is a separate editor in
the same package. Load and verify `Resources/MosaicKit/CaptionEditor.wasm`.
Each editor has a distinct registration, file and permission review.
Tile Studio’s approval does not carry over.

1. Select **caption** alone and choose **Start Preview**. Enter a caption
   such as `東京 👩🏽‍🎨`. Composition and corrections stay in the native text
   field until you press Return or **Send**. **Discard** resets the input
   locally. **Cancel Session** drops all pending actions.
2. Press **Send**, then **Review Changes**. Check the proposed value before
   choosing **Apply to Swift**. The guest can transform what you send.
3. Start a new session with just **showsCaption** and choose **Run Once**.
   Turn off **Show caption** and review the Boolean change. The badge keeps
   its caption and tiles when the caption is hidden.

[CaptionEditor.swift](../tests/editor_wasm/MosaicKit/Sources/MosaicKit/CaptionEditor.swift)
uses ordinary SwiftUI bindings. Its optional context lets the same editor
run in a native app and hide unavailable controls in a guest.

```swift
public struct CaptionEditor: Editor {
    @Editing var label: Caption
    private var context: EditorContext?

    public init(editing: EditorBinding<Caption>, context: EditorContext) {
        self.init(editing: editing)
        self.context = context
    }

    public var body: some View {
        VStack {
            if context?.allows("caption") != false {
                TextField("Caption", text: $label.caption)
            }
            if context?.allows("showsCaption") != false {
                Toggle("Show caption", isOn: $label.showsCaption)
            }
        }
    }
}
```

The reactor builds `endpoint.editor`. Editors that omit
`init(editing:context:)` keep their existing `init(editing:)`. The context
contains only names already in the snapshot. The endpoint and host check
each write even if the editor ignores the context.

## Start with one button

[GravityKit](../tests/editor_wasm/GravityKit) is an ordinary Swift library
package with a SwiftUI editor. The proof builds that library for WASI, links a
small SwiftUI app around it and runs the resulting reactor in WasmKit. The host
reads Isomer's view tree, taps its button, applies one change to an in-memory
Swift draft and starts a fresh reactor from the updated value.

In the native guest editor, choose **Load from Package** to load
`Resources/GravityKit/GravityEditor.wasm` or **Choose Wasm File…** to select
one local artifact. Compare the displayed SHA-256 digest with a value from
the developer. A registration alone cannot establish who built a module.
Check **gravity**, choose **Run Once**, tap **Increase gravity**, then review
the old and new values before choosing **Apply to Swift**. Cancelling leaves
the draft unchanged. Starting another edit requires a new grant.

Registration and file discovery are separate from execution. The catalog
uses the package's existing inventory and literal `Editor.swift` declarations.
It looks up exactly `Resources/<product>/<editor type>.wasm`. Without an
inventory or matching file, the user can still explicitly select a file.

## Create an editor

1. Add the `ShakerEditor` product from Shaker to your library target. The
   [sample manifest](../tests/editor_wasm/GravityKit/Package.swift) points at
   the local checkout. Use the path to your own trusted Shaker checkout.
2. Define the model and editor in that target. The model and its `#Editor`
   declaration may live in separate files.

```swift
import ShakerEditor
import SwiftUI

@Editable public struct Planet {
    @Editable(value: 9.81, range: 0...20) public var gravity: Double
}

public struct GravityEditor: Editor {
    @Editing var planet: Planet

    public var body: some View {
        VStack(spacing: 12) {
            Text("Gravity")
            Text(String(planet.gravity) + " m/s²")
            Button("Increase gravity") {
                planet.gravity = min(20, planet.gravity + 0.5)
            }
        }.padding()
    }
}

#Editor("Planet", using: GravityEditor.self) { Planet(gravity: 8.5) }
```

3. Register the product in the consuming project's `Editor.swift`. The host
   parses this file as a literal `EditorConfiguration`.

```swift
import ShakerEditorDescription

let editors = EditorConfiguration(editors: [
    .editor("Gravity", product: "GravityKit", type: "GravityEditor", accepts: .type("Planet")),
    .source,
])
```

4. Build the editor with the command below. It wraps your public editor with
   [Reactor.swift](../shared/compiler/editor/Reactor.swift). Its `Model()` must
   provide defaults for every property. The endpoint applies the granted
   fields to that initial value. A control must propose its edit immediately
   on activation. The endpoint supports one changed field per
   activation, with `String`, `Bool`, `Int`, `UInt`, `Float` and `Double` keys.
   Integer values must fit the guest's 32-bit integer type.

## Supported SwiftUI controls

The native host reads labels, text buttons, sliders, labeled single-line
`TextField` and standard labeled `Toggle` controls in order. Use a short
visible title for each field and switch, up to 128 UTF-8 bytes. Text
submissions may be empty and must fit 4,096 UTF-8 bytes. The field shows
the byte count and keeps overlong input local for correction. Line breaks
and hidden control characters are rejected. Joined scripts and emoji are
supported. Bind directly to the string or Boolean value. The host sends
one completed value and never forwards keystrokes, focus or selection.
Secure, multiline and custom submit handlers are unsupported.

The host also recognizes [grids of color buttons](../tests/editor_wasm/MosaicKit/Sources/MosaicKit/MosaicEditor.swift).
Use a `VStack` of equally long `HStack` rows. Give each `Button` a plain
style, a single `Rectangle().fill(color)` with opaque RGB components
in 0...1 and an accessibility label of up to 128 UTF-8 bytes. Include
row, column and color in the label. The host draws fixed 44-point
squares and forwards the selected button's tap to the module.

Each grid may have up to six columns and eight rows. The whole panel
must fit 32 interactive controls, 64 entries, 128 tree nodes, 24 levels
of wire messages and 64 KiB. Images, arbitrary host views,
gestures and presentations are unsupported. Arbitrary SwiftUI layouts
and modifiers do not survive this restricted projection.

## Build an editor from explicit Swift files

On macOS or Linux, start in a trusted Shaker checkout with Swift 6.4 and
Bazel. Build the CLI, the native macro executable and Shaker's matching
WebAssembly compiler and SwiftUI SDK. Only this setup step uses Shaker's
own build files.

```sh
shakerRoot="$PWD"
swift build -j 2 --product shaker
swift build -j 2 --target ShakerEditor
bin="$(swift build --show-bin-path)"
plugin="$bin/ShakerEditorMacros"
test -x "$plugin" || plugin="$bin/ShakerEditorMacros-tool"
test -x "$plugin" && "$bin/shaker" build-editor --help
bazel build -c opt //shared/compiler:toolchain //apple/shaker_ios_application:shaker_sdk
```

Suppose your own `GravityKit` package lives beside the Shaker checkout.
Save the complete model, editor and declaration above in
`Sources/GravityKit/GravityEditor.swift`. Build it from the same shell.

```sh
artifacts="$(mktemp -d)"
"$bin/shaker" build-editor \
  --package "$shakerRoot/../GravityKit" --module GravityKit --editor GravityEditor \
  --source Sources/GravityKit/GravityEditor.swift \
  --shaker-path "$shakerRoot" --macro-plugin "$plugin" \
  --output "$artifacts/GravityEditor.wasm"
```

The command prints the new file path and SHA-256. Keep the digest for
comparison in the host. Choose the artifact explicitly or include it in
the consuming package at `Resources/GravityKit/GravityEditor.wasm`. A
build grants no access to a client. Registration, field selection, preview
and approval remain separate.

For a split model, add `--source Sources/GravityKit/Planet.swift`.
For a helper imported as `import Units`, add
`--dependency Units=Sources/Units/Acceleration.swift`. Repeat the option
for each file in that module. List modules in dependency order by first
mention. Make imported declarations public. The editor can import
`ShakerEditor`, SwiftUI, the other modules in the selected SDK and up to
14 local helper modules.

Select up to 64 regular UTF-8 Swift files totaling at most 4 MiB under
`Sources/`. Paths are relative to `--package`, which defaults to the current
directory. The command reads only the selected package sources. It skips
package evaluation and dependency resolution, rejects links and writes
only to a new `.wasm` output. Diagnostics use the selected source paths.
Use trusted code, tools and SDKs. Compilation and the macro executable
run on your computer outside the guest sandbox.

### Discover or override the tools

The defaults follow `bazel-bin` in `--shaker-path`. If your checkout
uses a different symlink prefix, ask Bazel for the output directory.
Append `--swift-bin "$swiftBin" --wasm-root "$wasmRoot" --shaker-sdk "$shakerSDK"`
to the command above.

```sh
out="$(bazel info -c opt bazel-bin)"
tools="$out/shared/compiler/toolchain/shaker_toolchain"
swiftBin="$tools/usr/bin"
wasmRoot="$tools/data"
shakerSDK="$out/apple/shaker_ios_application/shaker_sdk"
"$swiftBin/wasm-ld" --version
```

You can also use a complete matching Swift distribution. Set `--swift-bin`
to the directory containing both `swift-frontend` and Swift's `wasm-ld`.
On Linux, if the bundled compiler cannot find `libswiftCore.so`, use the
full Swift installation. Check the linker version because a system
`wasm-ld` may be older. The Wasm SDK root may be the distribution's
`wasm32-unknown-wasip1` directory containing `WASI.sdk` and
`swift.xctoolchain`. Keep Shaker's SwiftUI SDK with `manifest.json`,
`include`, `modules` and `lib` together.

### Migrate from the repository proof

Replace `build_guest` and its positional paths with `shaker build-editor`
and the named options above. Give each `--source` a package-relative
path, including `Sources/<module>/`. The CLI requires an explicit editor
and source list even for GravityKit. The old entry point remains a test
adapter to the same builder.

To verify the repository fixtures with the optional native proof, run
these commands from the checkout after setup.

```sh
bazel build -c opt //tests/editor_wasm:prove
artifacts="$(mktemp -d)"
demo="$artifacts/GravityEditor.wasm"
"$bin/shaker" build-editor --shaker-path "$shakerRoot" --macro-plugin "$plugin" \
  --package tests/editor_wasm/GravityKit --module GravityKit --editor GravityEditor \
  --source Sources/GravityKit/Planet.swift --source Sources/GravityKit/GravityEditor.swift \
  --source Sources/GravityKit/Site.swift --output "$demo"
bazel-bin/tests/editor_wasm/prove "$demo" "$PWD/tests/editor_wasm/GravityKit"

artifact="$artifacts/MosaicEditor.wasm"
"$bin/shaker" build-editor --shaker-path "$shakerRoot" --macro-plugin "$plugin" \
  --package tests/editor_wasm/MosaicKit --module MosaicKit --editor MosaicEditor \
  --source Sources/MosaicKit/Mosaic.swift --source Sources/MosaicKit/MosaicEditor.swift \
  --output "$artifact"
bazel-bin/tests/editor_wasm/prove "$artifact" "$PWD/tests/editor_wasm/PixelBadge"

caption="$artifacts/CaptionEditor.wasm"
"$bin/shaker" build-editor --shaker-path "$shakerRoot" --macro-plugin "$plugin" \
  --package tests/editor_wasm/MosaicKit --module MosaicKit --editor CaptionEditor \
  --source Sources/MosaicKit/CaptionEditor.swift --output "$caption"
bazel-bin/tests/editor_wasm/prove "$caption" "$PWD/tests/editor_wasm/PixelBadge" MosaicKit.CaptionEditor
```

The first proof should show `8.5 m/s²`, change the selected site to `9.0`,
show `9.0 m/s²` on reload and then produce `9.5`.

To check both artifacts against a locally built browser site, use Node with
`playwright-core` and set `CHROMIUM` to the browser executable. These checks
serve only local files through Playwright in an isolated browser context.
The worker limits check also runs without a site or compiled editors.

```sh
node web/shaker_web_application/guest_editor_worker_test.cjs
node web/shaker_web_application/browser_guest_test.cjs "$SITE" "$(dirname "$artifact")"
```

The `prove` command runs the repository fixtures. It uses the same catalog,
interpreter and source edits as the app. For the badge it checks all 25
buttons, paints a tile, reloads, rotates, rejects stale and repeated edits
and restores the original draft. It then repeats the two actions in
preview mode and verifies that one Undo restores the draft. The caption
proof checks an empty line, the byte limit, composed Unicode, literal
Swift escaping, a separate Boolean grant and rejection of a tile grant.
To test installed fixtures, replace the Wasm file path with `--bundled`
and pass the exact registration ID as the final argument. The proof
leaves the files untouched.

## Embedding contract

The host chooses the exact product, type, indexed site and allowed fields
before launching a reactor. Treat every output byte as untrusted. The
[headless host](../tests/editor_wasm/Host.swift) demonstrates the call order.

1. Construct `WasmEditorSession(index:siteID:registration:fields:)` on the main
   actor. The snapshot is UTF-8 JSON with a per-action `generation` string and
   a `fields` dictionary mapping granted names to unquoted string values.
2. Initialize the reactor with `_initialize()`. Allocate 65,536 bytes with
   `iso_hot_alloc`, write `session.snapshot()` and call
   `shaker_editor_load(pointer, length)`. All ABI arguments and return values
   for the two editor exports are i32. A successful load returns 1.
3. Call `iso_hot_start(width, height)` and `iso_hot_render()`. Display the
   `iso_hot.render_tree` patches through the host's Isomer tree renderer.
   Send user actions through `iso_hot_event`.
4. Call `shaker_editor_change(pointer, 16384)`. Zero means no change, −1 means
   insufficient capacity, and a positive result is the reply's byte count.
   Copy those bytes, then free the scratch buffer with `iso_hot_free`. The
   JSON object contains only `generation`, `field` and `value` strings.
5. Review the values returned by `session.proposal(reply)`. Once approved,
   pass the reply and the **current** source buffers and revisions to
   `session.rewrite(_:sources:revisions:)`. It validates generation, grant,
   type, range, deadline and the original index. Apply the returned buffer
   via the host's revision-checked undo path. Discard the reactor and
   reindex before granting another edit.

For multi-action preview, construct the session with exactly one field and
`mode: .preview`. Pass each response to `try session.stage(reply)` in step
4. The host checks the field, type, range and generation and prepares a
new snapshot. Repeat steps 2–4 with that snapshot, a fresh interpreter and
the **same reviewed artifact bytes**. Keep any persistent state in the
granted model property. Local SwiftUI state disappears between actions.

Stop on request or at `WasmEditorSession.actionLimit`. If
`session.hasChanges`, use `try session.finishPreview()` to lock the exact
response for step 5. Review shows the original and final values. Call
`session.cancel()` on dismissal, errors or changes of project or draft.
Use one fixed `session.deadline` for all interpreters and the review. The
host must invalidate pending controls and proposals at expiry and verify
the project and active selection again before writing.

The native panel and the headless test use the same interpreter. It limits
the reactor to 128 MiB, 250 million units of fuel, a 10-second deadline
per execution phase and bounded tree and binding messages. It has
no project paths, service bindings, file descriptors or network access in
the guest. The native host checks tree depth, size and control types before
display. Use only reviewed artifacts. The sooner of the session deadline
and the phase timeout interrupts guest code. Module parsing runs in-process
with a 32 MiB file limit. It cannot be interrupted mid-parse. The host
checks the deadline again before instantiating the module.
