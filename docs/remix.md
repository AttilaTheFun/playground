# Share a Swift source file

[The player](https://attilathefun.github.io/shaker/play/) compiles a single
Swift file in your browser. A shared link runs the included Swift immediately
in the sandbox. Opening the player without a link starts
[Applause](../web/remix/Main.swift), a small SwiftUI view.

Tap **Clap** once, then **Remix**. Change `claps += 1` to `claps += 5`
and tap **Run**. The label still shows one clap. Tap **Clap** again to
see six. A syntax error leaves the last working build available through
**Play**.

**View Source** opens a read-only copy. **Save** downloads Main.swift and
**Open** lets you load a local file for review. Opening a file starts a
fresh project on its first successful **Run**, even if it has the same
source or screen name. Until then **Play** still shows the previous build
and sharing is disabled. Edits within a project keep compatible state.

A dot beside Main.swift means the text has changed since you opened it.
Undoing back to the original clears the dot. **Run** updates the preview,
and **Save** starts a download. Neither changes the open file. Check that
your download finished before leaving. The player asks before replacing
edits with another project link in the same tab. Browsers may skip the
warning when closing a tab, especially on phones.

**Share** previews the
running source before copying or sending a link. The link contains the
complete gzip-compressed Swift file in its URL fragment. Anyone with the
link can read it. Keep private information out of it, and save a file for
anything you need to keep. Some messaging services truncate long URLs.
The server receives the path, while the browser decodes the fragment.
Reloading the original link starts from the original source.

## Link formats

The player accepts both the original links and their explicit version 1 forms.

| Content | Original | Version 1 |
| --- | --- | --- |
| Gzip Swift source in unpadded base64url | `#swift=DATA` | `#v=1&swift=DATA` |
| One pinned Gist revision | `#gist=ID/REVISION` | `#v=1&gist=ID/REVISION` |

Each link carries one project. The version describes the link format, independently
of the compiler revision. Unknown versions stop before a Gist request or build.
Keep emitting original links until the deployed player accepts the new format.
Test both forms on the live site before changing the native share sheet.

## Scope

This player supports one game interface and a small SwiftUI subset. It compiles Swift
with FTLS in the browser. It does not load swift-frontend, LLVM or a
compilation service. The game in [Main.swift](../tests/remix/fixtures/Slalom/Main.swift)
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

In the browser select **Remix → Open**, choose
[the TapState test fixture](../tests/fixtures/swiftui/TapState.swift) from a checkout,
review it and tap **Run**. Tap the button, change `count += 1` to
`count += 3`, then run again. The next tap adds three to the existing
count. A new link shares the source, so recipients start at the initial
value. The Chromium check reads the fixture directly from the checkout.

If you press **Run** while a tap or Slalom frame is still being processed,
the old Swift finishes that action while the edit compiles. The replacement
uses the last valid result. If the action traps, its partial changes are
discarded. If compilation fails, you can close the editor and keep playing
with the previous build, including the last successful tap.

The host gives each tap or frame 1.5 seconds to reply. If the old worker
stops responding, the host closes it. **Run** can still install a valid
edit using the last confirmed state. The interrupted action is never
replayed against the new Swift.

An explicit `import SwiftUI` line selects FTLS snapshot mode. This
renderer supports the FTV3.0 and 3.1 subset with Int and Bool state,
text, buttons, conditions, stacks, navigation titles, colors and basic
layout. The shape subset includes rectangles, rounded rectangles, circles,
capsules and ellipses with one constant fill. Use an explicit RGB color,
white or black. A default scroll anchor has no visual effect until
ScrollView support arrives.
A host-owned DOM tree renders the checked records. This is a browser
preview, with approximate SwiftUI styling. Full Isomer rendering, gestures,
mutable collections and multi-file Swift packages still need work. Unsupported
source produces a diagnostic. There is no second compiler attempt.

Each redraw starts with a fresh instance of the compiled module, no
imports and one fixed 64 KiB page. The worker validates module sections,
signatures, schema, state types, action write masks, snapshot structure
and node identity. It only publishes an action after validating both
its complete state change and the resulting view. State migrates by
screen type and property name. Changing a property's type or a record's fields
keeps the previous preview running. Choose **Start over with this version**
to retry with the new Swift's initial values. A failed retry still keeps
the old preview. If an edited screen traps with the previous values,
Shaker offers a reset only after checking that the initial values draw.
A failed tap leaves the previous state intact. The reset affects only
preview state.

FTV3.2 adds one read-only collection of up to 32 Identifiable records.
The player can restore host-provided rows when their layout still matches.
It checks unique integer IDs, fields, optional enum tags and both memory
banks on each call. Swift source currently initializes the list empty.
Only the browser test supplies saved rows. It checks that reordering the
rows preserves view identity, and that malformed rows and incompatible
edits do not replace the last working preview.

## Prepare a private test site

On Linux, build from the FTLS revision and source archive checksum in
[ftls.json](../web/remix/ftls.json). Bazel uses the project's Swift and
WASI toolchains. The following stages a new local website and runs both
Chromium tests. Install Playwright Core, Chromium and unzip first.

```sh
bazel test -c opt //tools/shaker_game:pages_test
PAGES="$(bazel info -c opt bazel-bin)/tools/shaker_game/pages"
SITE="$(mktemp -d)"
cp "$PAGES"/play/* "$SITE/"
digest="$(node -p 'require("./web/remix/ftls.json").reactorSHA256')"
cp web/remix/index.html "$PAGES/runtime/ftls/$digest/ftls.wasm" "$SITE/"
node tests/remix/Player.cjs "$SITE"
bazel build -c opt //tests/fixtures/swiftui:examples //:shaker
BIN="$(bazel info -c opt bazel-bin)"
SHAKER_CLI="$BIN/shaker" node tests/remix/Projects.cjs "$PAGES" "$BIN/tests/fixtures/swiftui/apps"
node tests/remix/Pages.cjs "$PAGES"
```

The Projects check compares FTLS diagnostics for the eight self-contained
apps from the bundled Examples ZIP and checks that rejected builds preserve
state. It also exercises handoff through a temporary local Git repository.
The local copy uses the original index.html to load FTLS from the same
folder. The Pages test mocks the intended public URL and serves only the
verified files. A second origin simulates older hosted exports using
each of two earlier compiler pins. Bazel rebuilds these compilers from
their original sources and checks all three runtimes against the reviewed
inventory. Keep the old addresses available for earlier exports. Neither test
publishes or needs a GitHub account.

The site needs HTTPS or loopback
and ordinary static file serving with JavaScript and CSS content types.
The Chromium test serves a temporary local site, checks the shared link
in a second tab, and reports bytes transferred and time from navigation
to the first rendered playable state. Set `SHAKER_CLI` to the absolute path
of a game-enabled Shaker binary to compare a 90-frame replay with the
native host. The test never publishes.

## Review the proposed Pages files

The Linux headless test pass builds `//tools/shaker_game:pages`.
It compares the full sorted inventory and SHA-256 of every file with
[pages.sha256](../tools/shaker_game/pages.sha256). It also checks that
the runtime directory name matches the actual compiler digest. The
directory contains exactly the overlay for the existing site, with no
deployment step. Review file changes before updating the manifest.

The player uses FTLS `31f0cdbf` and retains `a848851a` and `b65b2b53` for older exports.
Both use the Swift 6.4.2 Linux ARM64 toolchain. BuildReactor.swift
compiles Bridge.swift to the relative filename Bridge.o
before linking. The original combined invocation puts a temporary path
in the Swift module hash, giving different Wasm bytes on every build.
The Swift runtime license is copied verbatim from the toolchain's
`usr/share/swift/LICENSE.txt`. The FTLS license comes from its source archive.
The WASI SDK contains no license files. WASI-LICENSES.txt collects the
upstream notices at [wasi-sdk-31](https://github.com/WebAssembly/wasi-libc/tree/2fc32bc81b9f07f8d9525edea59bfbaf760c06d6),
the revision selected by [Swift 6.4.2](https://github.com/swiftlang/swift/blob/swift-6.4.2-RELEASE/utils/update_checkout/update-checkout-config.json#L253).
Recheck all notices on updates. Never replace a published runtime at an existing
digest. Keep older runtime files when releasing new versions.

To withdraw the player, deploy a reviewed site without `play/` and its
navigation links. Preserve the published runtime directories for existing
hosted exports. Links to the withdrawn player will no longer open. If a
compiler must also be withdrawn, remove its digest directory explicitly.
Hosted exports pinned to it will fail on a fresh load. Bundled ZIP and
offline HTML exports keep their own copies. Removing a runtime cannot
recall files already downloaded or still in a browser cache.

## Measure first interaction

Run the timing pass separately against the same staged site.

```sh
SHAKER_TIMING=5 \
  node tests/remix/Player.cjs "$SITE" > timings.json
```

Each pair alternates which project opens first in a fresh Chromium
context. The second project opens in a new tab in that context. The
test verifies that the compiler transfers once. After the first Counter
tap it changes the increment from 1 to 3, runs and taps again. The
display must reach 4. Each sample includes three times in milliseconds
from navigation start or, for an edit, from Run. `compile` is just
the FTLS compilation duration. `ready` ends when the player publishes
the build. `handled` ends at the first observable response to a
programmatic click, when the Slalom score appears or the counter changes.
This excludes physical input latency and display scanout. Set
`SHAKER_EDIT_PAUSE_MS=250` to leave a quarter second between editing and
Run. The default is zero. The pause is excluded from the edit time and
recorded separately as `editPauseMs`.

`bytes` sums compressed response bodies actually sent by the loopback
server. For a lower bound, the test also loads a tiny trusted HTML and JavaScript
Counter twice in a fresh tab in the same context. It uses the same
programmatic click and waits for the same label change. It has no editor,
Swift compiler or isolation boundary. Its compile time is recorded as
null. Only the timing server offers this file.

The Counter source travels in the URL fragment, whose size appears
separately in `counterFragmentBytes`. The output includes raw samples,
medians and the browser version. A cold context still uses a running
browser and a local server. Network and phone timings will differ.

## Save an offline copy or export a website

Open **Share → Export website or offline copy** after a successful run.
Review the Swift, the displayed credit and the project name. The name
determines the filename. Both formats include the exact running source,
project metadata, the player and licenses. The HTML and the default ZIP
include the compiler too. Credits are plain text
and unverified. Anyone with the file can inspect the Swift.

* **Save .html** creates one self-contained file. Open it directly in
  desktop Chromium with no server or internet connection. You can play,
  inspect and edit the source, open another Swift file, and export again.
  To keep your changes, run the edit and save a new copy. The offline
  player offers file downloads only. It never puts a local path in a
  share link. Like any HTML document, open it only from a trusted sender.
* **Download .zip** creates a folder for static hosting. Unpack it on
  an HTTPS host or serve it on a local loopback address. Opening the
  extracted index.html directly does not load the separate modules.

To reduce the ZIP size, select **Smaller ZIP for online use** before
downloading. Each time you open Share this option starts off. The player
checks the published compiler before exporting. Visitors need access to
`https://attilathefun.github.io/shaker/runtime/ftls/<reactorSHA256>/ftls.wasm`.
Both export and playback verify the compiler bytes against ftls.json.
If the online player reports a version mismatch, choose **Remix** and **Run**.
Shaker requests a fresh compiler and checks it again, keeping the Swift in
the editor. Offline copies cannot fetch a replacement.
If the compiler is unavailable, clear the checkbox to include it in the ZIP
from a player with a working local compiler. The Chromium check uses a local Pages mock
and `unzip` to reopen each exported game under another path.

A Linux agent can also package a game without a browser. Supply a trusted
staged player directory from the previous section and a new output path.

```sh
shaker game-site tests/remix/fixtures/Slalom/Main.swift --player "$SITE" -o Slalom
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

### Sharing a browser origin

The online page never reads cookies, local or session storage, IndexedDB,
or Cache Storage. Browser-managed HTTP caching is sufficient. The only
remote inputs are the Gist API for an explicit pinned link and the
compiler at the pinned runtime address. Both requests omit credentials.
The player treats file and project names, author credits, Swift, diagnostic
messages and rendered labels as text. It creates the preview with fixed
DOM elements and styles and assigns strings using textContent or value.
ZIP paths are fixed. The sanitized project name affects only the download
name. The standalone file wraps variable data in base64 and replaces the
online content policy with one that disables all network connections.

The online policy allows the player's own modules and a hash of the
fixed inline frame bootstrap. It denies other inline scripts. If that
bootstrap changes, hash the UTF-8 bytes of the exact script body,
including the parentheses around the sandbox function and the final
invocation, and update index.html. Each frame has a second policy with
no network access. Its worker receives host code over a private channel.

The compiler worker can start while the browser downloads FTLS. Only
after verifying its digest does the player transfer the buffer to that
worker. When you edit a running project, the player can start a fresh
preview worker for the next Run. It receives no project code or state
until Run. Keep at most one empty preview frame for the editing session,
including while the page is hidden. Removing it on a timer or when Undo
restores the original text can erase Safari's Undo or Redo history. Run
uses the prepared frame if the project type matches and discards it
otherwise. Closing the editor or choosing another file also discards it.

When a preview is working and you open another Swift file, Shaker can
prepare a fresh compiler while you review it. Only the verified FTLS
runtime goes to that worker before **Run**. The file stays in the editor.
Closing the editor, picking a different file or waiting 30 seconds releases
the prepared compiler. Run starts a new one if needed. A failed build
keeps the previous preview and its state. A successful replacement
starts the new project with its own state.

The browser suite exercises both policies and the guest's work limit,
including an endless loop supplied in a source link. It checks literal
markup in file names, screen text, Swift, project names and a simulated
file read error, and refuses oversized raw and decompressed fragments.
