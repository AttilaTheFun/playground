# Slalom, a Swift source player experiment

Opening a link runs its Swift immediately in the sandbox, without a prompt. Start a run and steer between the
flags by dragging over the slope or holding an arrow key. Clear the first
gate, tap **Remix**, change the return value of `gateWidth()` from 92 to
240 and tap **Run**. The second gate is now wide enough to clear without
steering. The score survives. A syntax error leaves the last working build
available through **Play**.

**View Source** opens a read-only copy. **Save** downloads Main.swift and
**Open** lets you load a local file for review. **Share** previews the
running source before copying or sending a link. The link contains the
complete gzip-compressed Swift file in its URL fragment. Anyone with the
link can read it. Keep private information out of it, and save a file for
anything you need to keep. Some messaging services truncate long URLs.
The server receives the path, while the browser decodes the fragment.
Reloading the original link starts from the original source.

## Scope

This standalone prototype supports one game interface and a small SwiftUI subset. It compiles Swift
with FTLS in the browser. It does not load swift-frontend, LLVM or a
compilation service. The game in [Main.swift](../Examples/Slalom/Main.swift)
defines the physics, controls, collision rules, score and drawing commands.
The web shell paints those commands on Canvas 2D. The title and controls
belong to this example. Full SwiftUI projects, local package dependencies
and external assets need other hosts.

The versioned entry point `shakerV1() -> Float` returns 1. For this experiment
the pinned FTLS build flattens a Swift record of eight Float fields to
eight Wasm values. Keep field order stable across edits.

* `step` receives the previous eight numbers, elapsed seconds since the last
  tick, horizontal input in canvas coordinates and a button value (0 up,
  1 held, 2 start). It returns the next eight numbers. Slot 0 is the phase
  (0 ready, 1 playing, 2 finished) and slot 1 is the score.
* `draw` receives that state and a zero-based index. It returns eight
  numbers defining one shape, starting with a kind and 24-bit RGB color.
  Rectangles (1) use origin and size, ellipses (2) center and radii, and
  triangles (3) three vertices. A zero kind terminates the list. Coordinates
  refer to a 360 by 600 canvas.

## Try a SwiftUI screen

Build `//apple/shaker_ios_application:counter_sample` with Bazel. This
generates Shaker’s existing Counter project without building the iOS app.
In the browser select **Remix → Open**, choose that Counter.swift file,
review it and tap **Run**. Tap the button, change `count += 1` to
`count += 3`, then run again. The next tap adds three to the existing
count. A new link shares the source, so recipients start at the initial
value. Set `COUNTER` to the generated file path for the Chromium test.

An explicit `import SwiftUI` line selects FTLS snapshot mode. This
renderer supports the FTV3.0 and 3.1 subset with Int and Bool state,
text, buttons, conditions, stacks, navigation titles, colors and basic
layout. The shape subset includes rectangles, rounded rectangles, circles,
capsules and ellipses with one constant fill. Use an explicit RGB color,
white or black. A default scroll anchor has no visual effect until
ScrollView support arrives.
A host-owned DOM tree renders the checked records. This is a browser
preview, with approximate SwiftUI styling. Full Isomer rendering, gestures,
mutable collections and the other project templates still need work. Unsupported
source produces a diagnostic. There is no second compiler attempt.

Each redraw starts with a fresh instance of the compiled module, no
imports and one fixed 64 KiB page. The worker validates module sections,
signatures, schema, state types, action write masks, snapshot structure
and node identity. It only publishes an action after validating both
its complete state change and the resulting view. State migrates by
screen type and property name. Changing a property's type or a record's fields
keeps the previous preview running. Choose **Start over with this version**
to retry with the new Swift's initial values. A failed retry still keeps
the old preview. The reset affects only preview state.

FTV3.2 adds one read-only collection of up to 32 Identifiable records.
The player can restore host-provided rows when their layout still matches.
It checks unique integer IDs, fields, optional enum tags and both memory
banks on each call. Swift source currently initializes the list empty.
Only the browser test supplies saved rows. It checks that reordering the
rows preserves view identity, and that malformed rows and incompatible
edits do not replace the last working preview.

## Prepare a private test site

Use the browser reactor built from the FTLS revision in
[ftls.json](../web/remix/ftls.json) with Swift 6.4.2 and matching
WASI SDK. From that checkout run
`swift Tools/BrowserWorker/Check.swift "$WASI_ROOT" --stage "$BUNDLE"`
with Playwright Core and Chromium installed. Then from Shaker, with SITE
set to a new directory outside the checkout, run

```sh
mkdir "$SITE"
cp web/remix/* Examples/Slalom/Main.swift LICENSE "$BUNDLE/ftls.wasm" "$SITE/"
cp "$FTLS/LICENSE" "$SITE/FTLS-LICENSE.txt"
cp "$SWIFT_LICENSE" "$SITE/Swift-LICENSE.txt"
node tests/remix/Player.cjs "$SITE"
```

Use the matching Swift runtime license from the toolchain. The reactor
hash must match the reactor hash in ftls.json. The site needs HTTPS or loopback
and ordinary static file serving with JavaScript and CSS content types.
The Chromium test serves a temporary local site, checks the shared link
in a second tab, and reports bytes transferred and time from navigation
to the first rendered playable state. Set `SHAKER_CLI` to the absolute path
of a game-enabled Shaker binary to compare a 90-frame replay with the
native host. The test never publishes.

## Export a static website

Open **Share → Export website** after a successful run. Review the source,
the displayed credit and the project name. The name determines the ZIP
filename. The archive contains the player, licenses, the exact running
Main.swift and project.json. Credits are plain text and unverified.
Unpack it on a static HTTPS host. You can also serve the folder on a local
loopback address with no internet connection. Browsers need an HTTP origin
for module loading. A file URL is insufficient.

The download bundles the compiler. Tests exercise a smaller format using
`https://attilathefun.github.io/shaker/runtime/ftls/<reactorSHA256>/ftls.wasm`.
Both export and playback verify the compiler bytes against ftls.json.
The smaller format is hidden until a matching compiler has been deployed
with cross-origin reads enabled. The Chromium check uses a local Pages mock
and `unzip` to reopen each exported game under another path.

A Linux agent can also package a game without a browser. Supply a trusted
staged player directory from the previous section and a new output path.

```sh
shaker game-site Examples/Slalom/Main.swift --player "$SITE" -o Slalom
```

The new directory name becomes the project name unless you pass `--name`.
This command copies a fixed list of player files and replaces the example
with the selected Swift. It does not build the Swift or upload anything.
The browser compiles it when a visitor opens the site. Never use a player
supplied by an untrusted project.

## Isolation and limits

The parent accepts at most 64 KiB of UTF-8 source. A remote reference
must be a pinned `#gist=ID/REVISION` with a complete Main.swift in the
GitHub API response. Remote fetches omit credentials and disallow
redirects. Source text is never interpolated into executable script or
HTML. The compiler bytes are checked on every load. The pinned compiler reactor has a
128 MiB memory maximum.

The compiler and game each run in a Worker inside a separate sandboxed
frame with an opaque origin, a restrictive content policy and a private
message port. The guest has no imports, memory, table, filesystem or
network. One guest instance runs with fresh fuel on each call.
Each exported call gets 512 units. Entering a function or visiting a loop
header spends one unit. Split expensive work across frames. The parent accepts
only bounded numeric frames, with at most 512 marks. A candidate must
draw a valid frame before it can replace the active module. A later trap
pauses the game. The editor remains available.

Keep this experiment separate from signed-in pages until deployment,
native isolation and device testing are complete.
